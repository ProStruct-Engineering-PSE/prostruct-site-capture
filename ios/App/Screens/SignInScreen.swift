import CaptureModels
import SwiftUI
import VisitFlow

/// C-01 Sign in with an email code. Needed once; after that the app works offline. In Debug builds the engineer can
/// pick the demo server (STAND-IN, made-up projects) to run the whole flow with no server.
struct SignInScreen: View {
    @Bindable var app: AppModel
    @State private var model: SignInModel?
    @State private var step: SignInModel.Step = .email
    @State private var busy = false
    @State private var error: String?
    @State private var email = ""
    @State private var code = ""

    /// The dev server address, editable in test builds (the default is only a placeholder).
    private var devServerURL: Binding<String> {
        Binding(get: {
            if case .live(let url) = app.serverChoice { return url }
            return app.deps.defaultServerURL
        }, set: { app.serverChoice = .live(baseURL: $0.trimmingCharacters(in: .whitespaces)) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        BrandWordmark(height: 48)
                        Text("Site Capture").font(.title3.weight(.semibold)).foregroundStyle(Brand.teal)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
                Section {
                    Text("Sign in once with your work email. After that you can start and finish visits with no signal; "
                         + "you only need a connection to download projects and to upload.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if AppDependencies.isDebugBuild && !AppDependencies.screenshotMode {
                    Section("Server (test builds only)") {
                        Picker("Server", selection: $app.serverChoice) {
                            Text("Demo server (STAND-IN, made up)").tag(ServerChoice.demo)
                            Text("Dev server").tag(ServerChoice.live(baseURL: devServerURL.wrappedValue))
                        }
                        .disabled(app.deps.liveServer == nil)
                        if app.isDemoServer {
                            Text("Demo: any email works. Any 6-digit code works except 000000.").font(.callout)
                        } else {
                            // The dev server runs on Talha's Mac: type its address (server/README.md).
                            TextField("http://<your Mac's IP>:8080/v1", text: devServerURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text("The Mac and this phone must be on the same Wi-Fi.").font(.callout)
                        }
                    }
                }
                switch step {
                case .email:
                    Section("Email") {
                        TextField("name@company.com", text: $email)
                            .keyboardType(.emailAddress).textContentType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.send)
                            .onSubmit { if !busy && !email.isEmpty { Task { await send() } } }
                        Button("Send me a code") { Task { await send() } }
                            .buttonStyle(.brandPrimary)
                            .disabled(busy || email.isEmpty)
                    }
                case .code(let sentTo):
                    Section("Code sent to \(sentTo)") {
                        TextField("Code from the email", text: $code)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                            // The number pad hides the Sign in button on an iPhone: all 6 digits sign in by themselves,
                            // and the keypad has its own Sign in button.
                            .onChange(of: code) { _, new in
                                if new.filter(\.isNumber).count == 6, !busy { Task { await verify() } }
                            }
                            .toolbar {
                                ToolbarItemGroup(placement: .keyboard) {
                                    Spacer()
                                    Button("Sign in") { Task { await verify() } }
                                        .disabled(busy || code.isEmpty)
                                }
                            }
                        Button("Sign in") { Task { await verify() } }
                            .buttonStyle(.brandPrimary)
                            .disabled(busy || code.isEmpty)
                        Button("Use a different email") { model?.startOver(); sync() }
                    }
                case .signedIn(let e):
                    Section { Text("Signed in as \(e.name)") }
                }
                if busy { ProgressView("Please wait…") }
                if let error { Section { Text(error).foregroundStyle(Brand.error) } }
            }
            .navigationTitle("Site Capture")
            .onChange(of: app.serverChoice) { model = nil; step = .email }
        }
    }

    private func current() -> SignInModel {
        if let m = model { return m }
        let m = app.signInModel()
        model = m
        return m
    }

    private func sync() {
        guard let m = model else { return }
        step = m.step; busy = m.isBusy; error = m.errorMessage
        if case .signedIn = m.step { app.refreshSignedIn() }
    }

    private func send() async {
        let m = current()
        busy = true
        await m.sendCode(email: email)
        sync()
    }

    private func verify() async {
        let m = current()
        busy = true
        await m.verify(code: code)
        sync()
    }
}
