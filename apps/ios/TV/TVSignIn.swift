import SwiftUI

struct TVSignInView: View {
  @Environment(TVStore.self) private var store
  @State private var username = ""
  @State private var password = ""

  var body: some View {
    @Bindable var store = store
    ZStack {
      Backdrop(style: .stars, moving: true, accent: .orange).ignoresSafeArea()
      VStack(spacing: 28) {
        Text("AIOBooks").font(.system(size: 76, weight: .bold, design: .serif))
        Text("Sign in to your server. Your iPhone can type for you.")
          .foregroundStyle(.secondary)
        TextField("Server address, for example books.example.com", text: $store.server)
          .textContentType(.URL)
        TextField("Username", text: $username).textContentType(.username)
        SecureField("Password", text: $password).textContentType(.password)
        Button {
          Task { await store.signIn(username: username, password: password) }
        } label: {
          if store.busy { ProgressView() } else { Text("Sign in").frame(maxWidth: .infinity) }
        }
        .disabled(store.busy || store.server.isEmpty || username.isEmpty || password.isEmpty)
      }
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      .frame(width: 900)
    }
  }
}
