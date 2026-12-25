import AIOBooksKit
import PhotosUI
import SwiftUI

extension AppModel {
  private var avatarKey: String { "aio.avatar." + username }

  func loadAvatar() async {
    if avatar == nil, let data = UserDefaults.standard.data(forKey: avatarKey) { avatar = UIImage(data: data) }
    guard !offline, let response = try? await client.avatar() else { return }
    show(avatar: response.image)
  }

  func setAvatar(_ image: UIImage?) async {
    do {
      let response: AvatarResponse
      if let image {
        let side = 192.0, scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.82) { _ in
          image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        response = try await client.avatar(action: "set", image: data.base64EncodedString())
      } else {
        response = try await client.avatar(action: "clear")
      }
      show(avatar: response.image)
    } catch { report(error) }
  }

  private func show(avatar encoded: String) {
    let data = Data(base64Encoded: encoded).flatMap { $0.isEmpty ? nil : $0 }
    UserDefaults.standard.set(data, forKey: avatarKey)
    avatar = data.flatMap(UIImage.init)
  }

  /// The picture cut round, small enough for a bar button or a menu row.
  func avatarIcon(_ side: CGFloat) -> UIImage? {
    guard let avatar else { return nil }
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
      let box = CGRect(x: 0, y: 0, width: side, height: side)
      UIBezierPath(ovalIn: box).addClip()
      avatar.draw(in: box)
    }.withRenderingMode(.alwaysOriginal)
  }
}

struct AvatarButtons: View {
  @Environment(AppModel.self) private var model
  @State private var picked: PhotosPickerItem?

  var body: some View {
    PhotosPicker("Choose profile picture", selection: $picked, matching: .images)
      .disabled(model.offline)
      .onChange(of: picked) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            await model.setAvatar(image)
          }
          picked = nil
        }
      }
    if model.avatar != nil {
      Button("Remove profile picture", role: .destructive) { Task { await model.setAvatar(nil) } }
        .disabled(model.offline)
    }
  }
}
