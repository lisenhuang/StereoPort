import SwiftUI
import StereoCore
import UniformTypeIdentifiers

struct ConnectionSheet: View {
    @Bindable var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var generate = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connection settings").font(.title2.bold())
            if library.active {
                Label("Stop sharing to change these settings.", systemImage: "info.circle")
            }
            if library.addresses.isEmpty {
                Text("Connect to a private Wi-Fi network.").foregroundStyle(.orange)
            } else {
                Picker("Wi-Fi address", selection: $library.selectedAddress) {
                    ForEach(library.addresses, id: \.self) { Text($0).tag($0) }
                }.disabled(library.active || working)
            }
            Divider()
            Text("HTTPS for immersive VR").font(.headline)
            if let identity = library.identity {
                HStack {
                    Label(identity.automatic ? "Temporary certificate" : "Custom certificate",
                          systemImage: "lock.fill").foregroundStyle(Color.sea)
                    Spacer()
                    if let link = library.secureLink {
                        ShareLink(item: link) { Label("Share HTTPS link", systemImage: "square.and.arrow.up") }
                    } else {
                        Button("Change certificate") { library.identity = nil }.disabled(library.active)
                    }
                }
                Text("Check the website certificate’s SHA-256 fingerprint against this value before choosing “Proceed anyway” in your headset browser.")
                Text(identity.fingerprint).font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled).foregroundStyle(Color.sea)
                if let profile = identity.profile {
                    Divider()
                    Text("If your headset requires full trust").font(.headline)
                    Text("Share the public profile with your headset. Before installing, verify the root certificate’s SHA-256 fingerprint below. Trust affects the whole device.")
                    Text(profile.fingerprint).font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled).foregroundStyle(.secondary)
                    ShareLink(item: profile.url) { Label("Share public profile", systemImage: "square.and.arrow.up") }
                    Text("On Vision Pro, enable the certificate under Settings › General › About › Certificate Trust Settings. Remove the profile when you stop using it.")
                    Text(identity.automatic ? "This certificate changes when the app restarts or the Wi-Fi address changes." :
                          "Keep the .p12 file private. Import it again after restarting StereoPort.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Make sure the headset trusts the certificate for this address. Reimport the identity after restarting StereoPort.")
                }
            } else {
                Text("Start sharing to create a temporary certificate automatically. To reuse a certificate after quitting StereoPort, import or save a password-protected identity below.")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Certificate source", selection: $generate) {
                        Text("Import identity").tag(false)
                        Text("Create local identity").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    if generate {
                        Text("Save a 90-day encrypted .p12 file for this Mac. Then share a public certificate profile with your headset. Nothing is installed automatically.")
                        SecureField("New password (12+ printable ASCII characters)", text: $password)
                        SecureField("Confirm password", text: $confirm)
                        HStack {
                            Button("Create and save…") { createIdentity() }
                                .disabled(password.count < 12 || password != confirm || library.selectedAddress.isEmpty)
                            if working { ProgressView().controlSize(.small) }
                        }
                    } else {
                        Button(file?.lastPathComponent ?? "Choose .p12 or .pfx…") { chooseIdentity() }
                        if let file {
                            HStack {
                                SecureField("Certificate password", text: $password)
                            Button("Import") { load(file) }
                            }
                        }
                    }
                }.disabled(library.active || working)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 410).padding(26)
        .interactiveDismissDisabled(working)
        .onChange(of: generate) { clear() }
    }

    private func clear() {
        file = nil
        password = ""
        confirm = ""
        error = nil
    }

    private func chooseIdentity() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["p12", "pfx"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            clear()
            file = panel.url
        }
    }

    private func load(_ url: URL) {
        do {
            library.identity = try SharingIdentity(data: Data(contentsOf: url), password: password)
            clear()
        } catch {
            self.error = error.localizedDescription
            password = ""
        }
    }

    private func createIdentity() {
        let address = library.selectedAddress
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "StereoPort-\(address).p12"
        panel.message = "Save your private server identity somewhere safe on this Mac."
        if let type = UTType(filenameExtension: "p12") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let result = try await LocalCertificate.create(address: address, password: password)
                guard library.selectedAddress == address else { throw URLError(.networkConnectionLost) }
                let identity = try SharingIdentity(data: result.identity, password: password,
                                                   certificate: result.certificate)
                try result.identity.write(to: destination, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                library.identity = identity
                clear()
            } catch { self.error = error.localizedDescription }
        }
    }
}
