import CaptureModels
import SwiftUI
import VisitFlow

/// C-01 Sign in like Delivery Hub: the email first, then "Sign in with Google" for a Google email, or a code by email.
/// Needed once; after that the app works offline. In Debug builds the engineer can pick the demo server (STAND-IN,
/// made-up projects) to run the whole flow with no server.
struct SignInScreen: View {
    @Bindable var app: AppModel
    @State private var model: SignInModel?
    @State private var step: SignInModel.Step = .email
    @State private var busy = false
    @State private var error: String?
    @State private var email = ""
    @State private var code = ""
    @State private var googlePage = GoogleWebAuthorizer()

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
                    Text("Use the same email as in Delivery Hub.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                switch step {
                case .email:
                    Section("Email") {
                        TextField("name@company.com", text: $email)
                            .keyboardType(.emailAddress).textContentType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.continue)
                            .onSubmit { if !busy && !email.isEmpty { Task { await next() } } }
                        Button("Continue") { Task { await next() } }
                            .buttonStyle(.brandPrimary)
                            .disabled(busy || email.isEmpty)
                    }
                case .google(let address, _):
                    Section {
                        Text(address).font(.headline)
                        Button { Task { await google() } } label: {
                            HStack(spacing: 10) {
                                Text("G").font(.title3.weight(.bold)).foregroundStyle(Color(red: 0.26, green: 0.52, blue: 0.96))
                                Text("Sign in with Google")
                            }
                        }
                        .buttonStyle(GoogleButtonStyle())
                        .disabled(busy)
                        .listRowSeparator(.hidden)
                        Button("Email me a code instead") { Task { await codeInstead() } }
                            .disabled(busy)
                        Button("Use a different email") { model?.startOver(); sync() }
                            .disabled(busy)
                    } footer: {
                        Text("Pick the Google account for this email.")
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
                if AppDependencies.isDebugBuild && !AppDependencies.screenshotMode {
                    Section {
                        DisclosureGroup("Test options") {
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
                }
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

    private func next() async {
        let m = current()
        busy = true
        await m.continueWith(email: email)
        sync()
    }

    private func google() async {
        let m = current()
        busy = true
        await m.signInWithGoogle(using: googlePage)
        sync()
    }

    private func codeInstead() async {
        let m = current()
        busy = true
        await m.useCodeInstead()
        sync()
    }

    private func verify() async {
        let m = current()
        busy = true
        await m.verify(code: code)
        sync()
    }
}

/// Google's look for its sign-in button: white, a thin grey border, dark text (as on Delivery Hub's sign-in page).
private struct GoogleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color(white: 0.12))
            .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
            .background(Color.white.opacity(configuration.isPressed ? 0.85 : 1),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(white: 0.8), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.5)
    }
}
