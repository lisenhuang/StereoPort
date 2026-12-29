import SwiftUI
import CoreImage.CIFilterBuiltins
import StereoCore

struct SharingPanel: View {
    let library: Library
    @State private var copied = false
    @State private var enlarge = false

    var body: some View {
        HStack(spacing: 19) {
            if let link = library.link {
                Button { enlarge = true } label: { QRCode(link: link, size: 116) }
                    .buttonStyle(.plain).help("Enlarge QR code").accessibilityLabel("Enlarge QR code")
                    .popover(isPresented: $enlarge) { QRCode(link: link, size: 320).padding(18) }
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Circle().fill(Color.sea).frame(width: 8, height: 8)
                        Text("Sharing on Wi-Fi").font(.system(size: 18, weight: .semibold))
                    }
                    Text("Scan on the same Wi-Fi, then open HTTPS for VR.")
                        .foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 9) {
                        Text("http://\(library.selectedAddress)/…")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.sea)
                            .lineLimit(1).truncationMode(.middle)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link.absoluteString, forType: .string)
                            copied = true
                            Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                        } label: {
                            Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 29)
                                .background(.white.opacity(0.1), in: Capsule())
                        }.buttonStyle(.plain)
                        ShareLink(item: link) { Image(systemName: "square.and.arrow.up").frame(width: 26, height: 28) }
                            .buttonStyle(.plain).help("Share link").accessibilityLabel("Share link")
                    }
                    Button { library.showNetwork = true } label: {
                        Label("Check HTTPS certificate", systemImage: "lock.shield")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sea)
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button(action: library.stop) {
                    Label("Stop sharing", systemImage: "stop.fill")
                        .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 36)
                        .background(.white.opacity(0.10), in: Capsule())
                }.buttonStyle(.plain)
            } else {
                Image(systemName: "visionpro").font(.system(size: 32)).foregroundStyle(Color.sea)
                    .frame(width: 67, height: 67).background(Color.sea.opacity(0.09), in: Circle())
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect a headset").font(.title3.bold())
                    Text("Anyone on this network with the link can view all listed folders.")
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.white.opacity(0.78))
                    Button { library.showNetwork = true } label: {
                        Label("HTTP is unencrypted · HTTPS available for VR", systemImage: "lock.open")
                        .font(.system(size: 12)).foregroundStyle(Color.sea)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Button {
                    Task { await library.start() }
                } label: {
                    Label(library.starting ? "Starting…" : "Start sharing", systemImage: "qrcode")
                }
                .buttonStyle(SeaButton())
                .disabled(library.starting || library.items.isEmpty)
                .opacity(library.starting || library.items.isEmpty ? 0.55 : 1)
            }
        }
        .padding(.vertical, 15).padding(.horizontal, 19)
        .background(LinearGradient(colors: [Color.sea.opacity(0.15), .cyan.opacity(0.065)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.sea.opacity(0.22)) }
        .onChange(of: library.link) { copied = false }
    }
}

private struct QRCode: View {
    let link: URL
    let size: CGFloat

    var body: some View {
        Group {
            if let image = Self.makeImage(link) {
                Image(decorative: image, scale: 1).interpolation(.none).resizable()
            } else { Image(systemName: "qrcode").foregroundStyle(.black) }
        }
        .padding(size * 0.095).frame(width: size, height: size)
        .background(.white, in: RoundedRectangle(cornerRadius: 11))
    }

    static func makeImage(_ link: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
