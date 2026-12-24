import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var zoom
    @State private var showsLaunch = true

    var body: some View {
        Group {
            if app.api == nil {
                ConnectView()
                    .transition(.opacity)
            } else {
                screens
                    .transition(.opacity)
            }
        }
        .animation(Motion.unfold, value: app.api == nil)
        .background(Color.ground)
        .overlay {
            if showsLaunch {
                LaunchView {
                    withAnimation(Motion.unfold) { showsLaunch = false }
                }
                .transition(.opacity)
            }
        }
        .tint(Color.primary)
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            Task { await app.syncSteps() }
            Task { await app.sendWaitingWorkout() }
        }
    }

    private var screens: some View {
        @Bindable var app = app
        return VStack(spacing: 0) {
            TabView(selection: $app.tab) {
                Tab(value: AppTab.today) {
                    TodayView(zoom: zoom)
                        .toolbarVisibility(.hidden, for: .tabBar)
                }
                Tab(value: AppTab.chat) {
                    ChatView()
                        .toolbarVisibility(.hidden, for: .tabBar)
                }
                Tab(value: AppTab.health) {
                    HealthView()
                        .toolbarVisibility(.hidden, for: .tabBar)
                }
            }
            if !app.isTyping {
                Rule(color: .hairline)
                UnderlinePicker(values: AppTab.allCases, selection: $app.tab, title: \.title)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 4)
            }
        }
        .fullScreenCover(item: $app.editor) { request in
            if request.isNew {
                EditorView(target: request.target)
                    .navigationTransition(.zoom(sourceID: "add", in: zoom))
            } else {
                EditorView(target: request.target)
            }
        }
    }
}

/// Asks for the address of the server the first time the app opens.
struct ConnectView: View {
    @Environment(AppModel.self) private var app

    @State private var address = ""
    @State private var message: String?
    @State private var isConnecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("서버 주소")
                .font(.system(size: 40, weight: .bold))
                .padding(.top, 48)
            Text("Tailscale에서 보이는 PC 주소를 적어 주세요.")
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            TextField("pc.example.ts.net", text: $address)
                .font(.title2.weight(.semibold))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit(connect)
                .frame(height: 56)
                .padding(.top, 32)
            Rule()
            if let message {
                Text(message)
                    .foregroundStyle(Color.sunday)
                    .padding(.top, 12)
                    .transition(Motion.fold)
            }
            Spacer()
            Button(action: connect) {
                Text(isConnecting ? "연결하는 중" : "연결")
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(address.isEmpty || isConnecting)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
    }

    private func connect() {
        guard !address.isEmpty, !isConnecting else { return }
        isConnecting = true
        Task {
            do {
                try await app.connect(to: address)
            } catch {
                withAnimation(Motion.unfold) { message = error.localizedDescription }
            }
            isConnecting = false
        }
    }
}
