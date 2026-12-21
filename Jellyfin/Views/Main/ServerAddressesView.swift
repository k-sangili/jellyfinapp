import SwiftUI

/// Manage the addresses the app may use to reach the server (home LAN, Tailscale, …)
/// and the bitrate cap used when not on the LAN.
struct ServerAddressesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newAddress = ""
    @State private var adding = false
    @State private var error: String?
    @AppStorage("jf.remoteBitrate") private var remoteBitrate = 20_000_000

    private let bitrates: [(String, Int)] = [
        ("Maximum", DeviceProfile.maxBitrate), ("40 Mbps", 40_000_000), ("20 Mbps", 20_000_000),
        ("10 Mbps", 10_000_000), ("6 Mbps", 6_000_000), ("3 Mbps", 3_000_000),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Server Addresses").font(.title2.bold())
                Text("The app uses whichever address answers first, so it works at home on your LAN and away over Tailscale. It re-checks when your network changes.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(app.serverAddresses, id: \.self) { url in
                    HStack(spacing: 10) {
                        Image(systemName: icon(url)).foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.absoluteString).font(.system(.body, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                            Text(kind(url)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if url == app.client?.baseURL {
                            Label("In use", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.green)
                        } else {
                            Button { app.removeServerAddress(url) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Remove")
                        }
                    }
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    Divider().opacity(url == app.serverAddresses.last ? 0 : 1)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.05)))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Add address, e.g. 100.101.102.103 or jellyfin.tailnet.ts.net", text: $newAddress)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button(action: add) {
                        if adding { ProgressView().controlSize(.small) } else { Text("Add") }
                    }
                    .disabled(newAddress.trimmingCharacters(in: .whitespaces).isEmpty || adding)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remote streaming quality").font(.headline)
                    Text("Used over Tailscale or the internet. On your LAN, playback is always full quality.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $remoteBitrate) {
                    ForEach(bitrates, id: \.1) { Text($0.0).tag($0.1) }
                }
                .labelsHidden().fixedSize()
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private func add() {
        let text = newAddress
        adding = true; error = nil
        Task {
            do { try await app.addServerAddress(text); newAddress = "" }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            adding = false
        }
    }

    private func kind(_ url: URL) -> String {
        if JellyfinClient.isTailscale(url) { return "Tailscale" }
        if JellyfinClient.isLAN(url) { return "Local network" }
        return "Internet"
    }

    private func icon(_ url: URL) -> String {
        if JellyfinClient.isTailscale(url) { return "point.3.connected.trianglepath.dotted" }
        if JellyfinClient.isLAN(url) { return "house" }
        return "globe"
    }
}
