import AmpliFiKit
import SwiftUI

struct SignInView: View {
    @Environment(RouterModel.self) private var model
    @State private var address = ""
    @State private var password = ""
    @FocusState private var passwordFocused: Bool

    private var routers: [DiscoveredUnit] {
        let routers = model.discovered.filter(\.isRouter)
        return routers.isEmpty ? model.discovered : routers
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(routers.first.map { "Sign in to \($0.name)" } ?? "Sign in to your router").font(.title2.bold())
                Text(subtitle).foregroundStyle(.secondary)
            }
            Form {
                TextField("Address", text: $address, prompt: Text("192.168.0.1"))
                SecureField("Password", text: $password)
                    .focused($passwordFocused)
                    .onSubmit(submit)
            }
            .formStyle(.columns)
            .textFieldStyle(.roundedBorder)
            .frame(width: 320)
            .padding(20)
            .card()
            .disabled(model.phase == .connecting)

            if let error = model.signInError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .frame(maxWidth: 380)
            }
            HStack(spacing: 10) {
                if model.phase == .connecting { ProgressView().controlSize(.small) }
                Button("Sign In", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.isEmpty || password.isEmpty || model.phase == .connecting)
            }
            Text("Use the router’s admin password. It is saved in your Keychain and never sent over the network.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            address = model.host
            passwordFocused = true
        }
        .onChange(of: routers, initial: true) {
            if address.isEmpty, let router = routers.first { address = router.ip.description }
        }
        .toolbar {
            Button("Search for Routers", systemImage: "arrow.clockwise") { Task { await model.scan() } }
                .disabled(model.isScanning)
        }
    }

    private var subtitle: String {
        if let r = routers.first { return [r.model, r.firmware].compactMap(\.self).joined(separator: " · ") }
        return model.isScanning ? "Looking for AmpliFi routers…" : "No router found. Allow Local Network access, or enter its address."
    }

    private func submit() {
        guard !address.isEmpty, !password.isEmpty else { return }
        model.signIn(host: address, password: password)
        password = ""
    }
}
