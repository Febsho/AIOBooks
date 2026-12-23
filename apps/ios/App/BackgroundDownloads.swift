import AIOBooksKit
import CryptoKit
import UIKit
import UserNotifications

@MainActor final class DownloadDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return true
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }

  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    guard identifier == BackgroundDownloads.identifier else { return completionHandler() }
    BackgroundDownloads.shared.wake(completionHandler)
  }
}

// The main delegate queue serializes file installation, attachment and removal.
@MainActor final class BackgroundDownloads: NSObject, OfflineFileDownloader,
  @preconcurrency URLSessionDownloadDelegate
{
  static let shared = BackgroundDownloads()
  static let identifier = "me.febsho.aiobooks.offline"
  private let root = URL.applicationSupportDirectory
  private var completion: (() -> Void)?
  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
    config.sessionSendsLaunchEvents = true
    config.isDiscretionary = false
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    return URLSession(configuration: config, delegate: self, delegateQueue: .main)
  }()

  func wake(_ completion: @escaping () -> Void) {
    self.completion = completion
    _ = session
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    let handler = completion
    completion = nil
    handler?()
  }

  private struct Batch {
    var tasks: [String: URLSessionTask]
    let count: Int
    let credential: String
    let progress: @Sendable (Double) -> Void
    let continuation: CheckedContinuation<Void, Error>
    var fractions: [String: Double] = [:]
    var partial = 0.0

    mutating func update(_ path: String, fraction: Double) {
      let previous = fractions[path] ?? 0
      guard fraction > previous else { return }
      fractions[path] = fraction
      let before = partial
      partial += fraction - previous
      if fraction == 1 || Int(before * 1000 / Double(count)) != Int(partial * 1000 / Double(count)) {
        progress(min(1, partial / Double(count)))
      }
    }
  }

  // A delayed 401 must not sign out a new session. Never persist the cookie itself.
  private func credential(_ request: URLRequest?) -> String {
    let cookie = request?.value(forHTTPHeaderField: "Cookie") ?? ""
    return Data(SHA256.hash(data: Data(cookie.utf8))).base64EncodedString()
  }

  private var batches: [String: Batch] = [:]

  func download(_ files: [URL: URLRequest], progress: @escaping @Sendable (Double) -> Void) async throws {
    let entries = try files.map { (try OfflineFile(destination: $0.key, root: root), $0.value) }
    guard let (first, request) = entries.first else { return }
    let id = first.titleID
    let existing = await session.allTasks
    try Task.checkCancellation()
    guard batches[id] == nil else { throw CancellationError() }
    let cookieID = credential(request)
    let key = "downloadError." + id
    if let message = UserDefaults.standard.string(forKey: key) {
      UserDefaults.standard.removeObject(forKey: key)
      if message == "401." + cookieID { throw ClientError.unauthorized(nil) }
      if !message.hasPrefix("401.") {
        throw NSError(domain: Self.identifier, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
      }
    }
    var running: [String: URLSessionTask] = [:]
    // Finished tasks send no further callbacks, so only live ones can be reattached.
    for task in existing where task.state == .running || task.state == .suspended {
      if let path = task.taskDescription { running[path] = task }
    }
    try await withCheckedThrowingContinuation { continuation in
      var batch = Batch(tasks: [:], count: files.count, credential: cookieID,
                        progress: progress, continuation: continuation)
      for (file, request) in entries {
        if FileManager.default.fileExists(atPath: file.url.path) {
          batch.update(file.path, fraction: 1)
          continue
        }
        let previous = running[file.path]
        let attached = previous?.originalRequest?.allowsCellularAccess == request.allowsCellularAccess ? previous : nil
        let task = attached ?? session.downloadTask(with: request)
        if attached == nil { previous?.cancel() }
        task.taskDescription = file.path
        batch.tasks[file.path] = task
        batch.update(file.path, fraction: task.progress.fractionCompleted)
        if task.state == .suspended { task.resume() }
        if attached != nil { watch(task, id: id, path: file.path, request: request) }
      }
      progress(batch.partial / Double(batch.count))
      if batch.tasks.isEmpty { continuation.resume() }
      else { batches[id] = batch }
    }
  }

  // After the app was killed, the system can report a transfer as running although it never
  // receives another byte. Restart a reattached one that stays silent while the app is open.
  private func watch(_ task: URLSessionTask, id: String, path: String, request: URLRequest) {
    let received = task.countOfBytesReceived
    Task {
      try? await Task.sleep(for: .seconds(10))
      guard UIApplication.shared.applicationState != .background,
            batches[id]?.tasks[path]?.taskIdentifier == task.taskIdentifier,
            task.countOfBytesReceived == received else { return }
      let replacement = session.downloadTask(with: request)
      replacement.taskDescription = path
      batches[id]?.tasks[path] = replacement
      replacement.resume()
      task.cancel()
    }
  }

  func cancel(_ id: String) {
    UserDefaults.standard.removeObject(forKey: "downloadError." + id)
    if let batch = batches.removeValue(forKey: id) {
      batch.tasks.values.forEach { $0.cancel() }
      batch.continuation.resume(throwing: CancellationError())
    } else {
      // Sign-out or removal can precede attachment on a cold launch.
      session.getAllTasks { tasks in
        for task in tasks where task.taskDescription?.contains("/offline/\(id)/") == true {
          task.cancel()
        }
      }
    }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                  totalBytesExpectedToWrite: Int64) {
    guard totalBytesExpectedToWrite > 0, let path = downloadTask.taskDescription,
          let file = try? OfflineFile(path: path, root: root),
          batches[file.titleID]?.tasks[path]?.taskIdentifier == downloadTask.taskIdentifier else { return }
    let fraction = min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    batches[file.titleID]?.update(path, fraction: fraction)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard let path = downloadTask.taskDescription, let file = try? OfflineFile(path: path, root: root) else { return }
    do {
      try file.install(location, original: downloadTask.originalRequest?.url, response: downloadTask.response)
    } catch {
      finish(downloadTask, error: error)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    finish(task, error: error)
  }

  private func finish(_ task: URLSessionTask, error: Error?) {
    guard let path = task.taskDescription, let file = try? OfflineFile(path: path, root: root) else { return }
    let directory = file.url.deletingLastPathComponent()
    let id = file.titleID
    guard batches[id]?.tasks[path]?.taskIdentifier == task.taskIdentifier else {
      if let error, (error as? URLError)?.code != .cancelled,
         FileManager.default.fileExists(atPath: directory.path) {
        let key = "downloadError." + id
        if case ClientError.unauthorized = error {
          UserDefaults.standard.set("401." + credential(task.originalRequest), forKey: key)
        } else if UserDefaults.standard.string(forKey: key) == nil {
          UserDefaults.standard.set(errorMessage(error), forKey: key)
        }
      }
      return
    }
    batches[id]?.tasks[path] = nil
    if let error, let batch = batches.removeValue(forKey: id) {
      batch.tasks.values.forEach { $0.cancel() }
      if case ClientError.unauthorized = error, credential(task.originalRequest) != batch.credential {
        batch.continuation.resume(throwing: ClientError.sessionChanged)
      } else {
        batch.continuation.resume(throwing: error)
      }
    } else {
      batches[id]?.update(path, fraction: 1)
      if batches[id]?.tasks.isEmpty == true {
        batches.removeValue(forKey: id)?.continuation.resume()
      }
    }
  }
}
