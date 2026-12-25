import AIOBooksKit
import SwiftUI

struct ProfileBadge: View {
  let name: String
  var size: CGFloat = 32
  @Environment(AppModel.self) private var model: AppModel?

  var body: some View {
    if let model, model.username == name, let avatar = model.avatar {
      Image(uiImage: avatar).resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle)
        .accessibilityHidden(true)
    } else {
      letter
    }
  }

  private var letter: some View {
    // A stable colour per name. `hashValue` changes with every launch.
    let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
    return Text(name.prefix(1).uppercased())
      .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(Color(hue: hue, saturation: 0.55, brightness: 0.7).gradient, in: .circle)
      .accessibilityHidden(true)
  }
}

struct ProfilesView: View {
  @Environment(AppModel.self) private var model
  @Environment(Session.self) private var session
  @State private var accounts: ServerAccounts?
  @State private var name = ""
  @State private var current = ""
  @State private var password = ""
  @State private var busy = false
  @State private var message = ""
  @State private var failed = false

  var body: some View {
    Form {
      Section {
        Label { Text(model.username) } icon: { ProfileBadge(name: model.username) }
        AvatarButtons()
        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
          model.signOut()
        }
      } footer: {
        Text("Sign out to sign in to a different account.")
      }
      Section("Change account details") {
        SecureField("Current password", text: $current).textContentType(.password)
        TextField("New username", text: $name).textContentType(.username)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Button("Change username") {
          Task { await update(rename: true) }
        }.disabled(current.isEmpty || name.isEmpty)
        SecureField("New password", text: $password).textContentType(.newPassword)
        Button("Change password") {
          Task { await update(rename: false) }
        }.disabled(current.isEmpty || password.count < 8)
        if !message.isEmpty { SettingsStatus(message: message, isError: failed) }
      }.disabled(busy || model.offline)
      if accounts?.host == true && !model.offline {
        NavigationLink("Server users", value: Route.serverUsers)
        NavigationLink("Seeding") { SeedingView() }
      }
    }
    .settingsPage("Account settings")
    .task(id: model.offline) {
      guard !model.offline else { accounts = nil; return }
      do { accounts = try await model.client.accounts() } catch { model.expired(error) }
    }
  }

  private func update(rename: Bool) async {
    guard !busy, model.active else { return }
    busy = true
    defer { busy = false }
    do {
      if rename {
        let response = try await model.client.renameAccount(username: name, current: current)
        session.updateUsername(response.me, for: model)
        accounts = response
        name = ""
      } else {
        accounts = try await model.client.changePassword(password, current: current)
        password = ""
      }
      current = ""
      failed = false
      message = rename ? "Username changed." : "Password changed."
    } catch {
      guard !model.expired(error) else { return }
      failed = true
      message = errorMessage(error)
    }
  }
}

struct ServerUsersView: View {
  @Environment(AppModel.self) private var model
  @State private var accounts: ServerAccounts?
  @State private var busy = false
  @State private var message: String?

  var body: some View {
    Form {
      if !model.offline, let accounts, accounts.host == true {
        Section("Pending registrations") {
          if accounts.pending?.isEmpty != false { Text("No pending registrations").foregroundStyle(.secondary) }
          ForEach(accounts.pending ?? [], id: \.name) { request in
            LabeledContent(request.name) {
              Button("Approve") { Task { await decide(request.name, approve: true) } }
                .buttonStyle(.borderless)
              Button("Reject", role: .destructive) { Task { await decide(request.name, approve: false) } }
                .buttonStyle(.borderless)
            }
          }
        }
        ForEach((accounts.profiles ?? []).filter { !$0.host }, id: \.name) { profile in
          Section(profile.name) {
            Toggle("Admin", isOn: Binding(get: { profile.admin == true }, set: { admin in
              Task { await change { try await model.client.setAdmin(username: profile.name, admin: admin) } }
            }))
            if profile.admin != true {
              Toggle("Uses the host's connections", isOn: Binding(get: { profile.shared }, set: { share in
                Task { await change { try await model.client.shareHostConnections(username: profile.name, share: share) } }
              }))
            }
          }
        }
        if let status = accounts.status { ServerStatusSection(status: status) }
      }
      if let message { SettingsStatus(message: message, isError: true) }
    }
    .disabled(busy)
    .settingsPage("Server users")
    .task(id: model.offline) {
      if model.offline { accounts = nil }
      else { await change { try await model.client.accounts() } }
    }
  }

  private func decide(_ username: String, approve: Bool) async {
    await change { try await model.client.decideRegistration(username: username, approve: approve) }
  }

  private func change(_ operation: () async throws -> ServerAccounts) async {
    guard !busy, model.active else { return }
    busy = true
    message = nil
    defer { busy = false }
    do { accounts = try await operation() }
    catch {
      if !model.expired(error) { message = errorMessage(error) }
    }
  }
}

private struct ServerStatusSection: View {
  let status: ServerAccounts.Status

  var body: some View {
    Section("Server") {
      ForEach(Array(status.disks.enumerated()), id: \.offset) { _, disk in
        meter(disk.name ?? "Storage", disk, note: "\(size(disk.free)) free of \(size(disk.total))")
      }
      if let memory = status.memory {
        meter("Memory", memory, note: "\(size(memory.used)) used of \(size(memory.total))")
      }
      if let load = status.load {
        LabeledContent("Processor load", value: "\(load.formatted(.number.precision(.fractionLength(2)))) on \(status.cpus) cores")
      }
      if let uptime = status.uptime {
        LabeledContent("Running for", value: Duration.seconds(uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))
      }
    }
  }

  private func meter(_ name: String, _ space: ServerAccounts.Status.Space, note: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent(name, value: note)
      ProgressView(value: space.total > 0 ? min(1, Double(space.used) / Double(space.total)) : 0)
    }
  }

  private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
