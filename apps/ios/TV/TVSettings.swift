import SwiftUI

struct TVSettingsView: View {
  @Environment(TVStore.self) private var store
  @Environment(TVPlayback.self) private var playback
  @AppStorage("aio.tv.player") private var player = "classic"
  @AppStorage("aio.tv.backdrop") private var backdrop = "stars"
  @AppStorage("aio.tv.backdropEverywhere") private var everywhere = false
  @AppStorage("aio.tv.skip") private var skip = "30"

  var body: some View {
    Form {
      Section("Appearance") {
        Picker("Player design", selection: $player) {
          ForEach(PlayerDesign.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        Picker("Moving background", selection: $backdrop) {
          ForEach(BackdropStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        Toggle("Background on every page", isOn: $everywhere)
      }
      Section("Listening") {
        Picker("Skip buttons", selection: $skip) {
          ForEach(["10", "15", "30", "45"], id: \.self) { Text($0 + " seconds").tag($0) }
        }
      }
      Section("Account") {
        LabeledContent("Signed in as", value: store.username)
        LabeledContent("Server", value: store.server)
        Button("Sign out", role: .destructive) {
          playback.stop()
          Task { await store.signOut() }
        }
      }
    }
    .background { TVCanvas() }
  }
}
