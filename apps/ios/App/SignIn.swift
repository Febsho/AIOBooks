import SwiftUI

struct SignInView: View {
  @Environment(Session.self) private var session
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorScheme) private var scheme
  @State private var user = ""
  @State private var password = ""
  @Environment(\.scenePhase) private var phase
  @State private var markVisible = false
  @State private var lifted = 0.0
  @FocusState private var focus: Field?
  enum Field { case server, user, password }
  var ready: Bool {
    !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
      && !session.server.isEmpty && !session.busy
  }
  var body: some View {
    @Bindable var session = session
    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 24) {
          VStack(spacing: 10) {
            mark.onScrollVisibilityChange(threshold: 0.01) { markVisible = $0 }
            Text("AIOBooks").font(.bookHeading)
          }
          VStack(spacing: 6) {
            Text("Sign in").font(.title2.bold())
          }
          if !session.profiles.isEmpty {
            if AdaptiveLayout(size: geometry.size).isWide {
              if session.profiles.count <= 4 {
                HStack(spacing: 18) { profileButtons }
                  .disabled(session.busy)
              } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 18)], spacing: 12) {
                  profileButtons
                }.disabled(session.busy)
              }
            } else {
              ScrollView(.horizontal) {
                HStack(spacing: 18) { profileButtons }.padding(.horizontal, 4)
              }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .disabled(session.busy)
            }
          }
          VStack(spacing: 0) {
            row("server.rack") {
              TextField("Server URL", text: $session.server).keyboardType(.URL).textContentType(
                .URL
              ).focused($focus, equals: .server).onSubmit { focus = .user }
            }
            Divider()
            row("person") {
              TextField("Username", text: $user).textContentType(.username).focused(
                $focus, equals: .user
              ).onSubmit { focus = .password }
            }
            Divider()
            row("key") {
              SecureField("Password", text: $password).textContentType(.password).focused(
                $focus, equals: .password
              ).submitLabel(.done).onSubmit(submit)
            }
          }
          .submitLabel(.next).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(
            session.busy
          )
          .padding(.horizontal, 16)
          .glassEffect(.regular, in: .rect(cornerRadius: 24))
          if let message = session.message {
            Text(message).foregroundStyle(message == "Please sign in again." ? Color.secondary : Color.red).font(.callout).multilineTextAlignment(.center)
          }
          Button(action: submit) {
            Group { if session.busy { ProgressView() } else { Text("Sign in").bold() } }
              .frame(maxWidth: .infinity).padding(.vertical, 6).foregroundStyle(.black)
          }.buttonStyle(.glassProminent).controlSize(.large).disabled(!ready)
        }
        .frame(maxWidth: 430).padding(24).frame(maxWidth: .infinity)
        .frame(minHeight: geometry.size.height)
      }
      .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
      .background {
        if !solid {
          RadialGradient(
            colors: [Color.orange.opacity(0.24), Color.pink.opacity(0.10), .clear],
            center: .init(x: 0.5 + 0.15 * lifted, y: 0.2), startRadius: 0, endRadius: 480
          ).ignoresSafeArea()
        }
      }
    }
    .onAppear { user = session.suggestedUser }
    .oscillate($lifted, running: phase == .active && !reduce && markVisible, seconds: 4)
  }
  private var profileButtons: some View {
    ForEach(session.profiles) { profile in
      Button {
        password = ""
        user = profile.username
        Task { await session.switchTo(profile) }
      } label: {
        VStack(spacing: 6) {
          ProfileBadge(name: profile.username, size: 56)
          Text(profile.username).font(.caption).lineLimit(1)
        }.frame(width: 76)
      }
      .buttonStyle(HomePressStyle())
      .contextMenu {
        Button("Remove from this device", systemImage: "trash", role: .destructive) {
          session.forget(profile)
        }
      }
    }
  }
  var mark: some View {
    HStack(alignment: .center, spacing: 4) {
      ForEach(0..<8) { i in
        let index = min(i, 7 - i)
        Capsule().fill(
          LinearGradient(
            colors: [
              scheme == .dark ? .white : .orange, Color(rgb: "#ff9962"), Color(rgb: "#ed5654"),
            ], startPoint: .top, endPoint: .bottom)
        )
        .frame(width: 9, height: [46, 60, 78, 66][index])
        .offset(y: CGFloat(index * 4) + (CGFloat(index - 2) * 1.5 * (1 + lifted)))
      }
    }.frame(height: 100).accessibilityHidden(true)
  }
  func row<V: View>(_ symbol: String, @ViewBuilder field: () -> V) -> some View {
    HStack(spacing: 14) {
      Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(
        true)
      field()
    }
    .padding(.vertical, 16)
  }
  func submit() {
    guard ready else { return }
    focus = nil
    Task {
      await session.authenticate(user.trimmingCharacters(in: .whitespacesAndNewlines), password)
      if session.model != nil { password = "" }
    }
  }
}
