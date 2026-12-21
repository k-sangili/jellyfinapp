import Foundation
import WatchConnectivity
import os

private let log = Logger(subsystem: "com.kamesh.jellyfin.phone", category: "watch")

/// Sets up the Apple Watch app from the iPhone's sign-in:
/// 1. pushes the server's addresses to the watch (application context), so it can connect;
/// 2. approves the Quick Connect code the watch then sends, so the watch gets its own token.
/// The phone's own token never leaves the phone.
@MainActor
final class PhoneWatchBridge: NSObject {
    static let shared = PhoneWatchBridge()
    private weak var app: AppModel?
    private var lastPushed: Data?

    func attach(_ app: AppModel) {
        self.app = app
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        observe()
    }

    /// Re-pushes whenever the signed-in user or server addresses change.
    private func observe() {
        withObservationTracking {
            _ = app?.user?.id
            _ = app?.serverAddresses
            _ = app?.client?.baseURL
        } onChange: {
            Task { @MainActor in
                self.push()
                self.observe()
            }
        }
        push()
    }

    private func push() {
        guard WCSession.default.activationState == .activated, let app else { return }
        var payload = WatchSetup(signedIn: false)
        if let user = app.user, let client = app.client {
            let addrs = ([client.baseURL] + app.serverAddresses)
            var seen = Set<String>()
            payload = WatchSetup(signedIn: true,
                                 addresses: addrs.filter { seen.insert($0.absoluteString).inserted },
                                 serverName: app.serverInfo?.serverName, userName: user.name, userId: user.id)
        }
        guard let data = try? JSONEncoder().encode(payload), data != lastPushed else { return }
        do {
            try WCSession.default.updateApplicationContext(["setup": data])
            lastPushed = data
            log.info("pushed watch setup (signedIn: \(payload.signedIn))")
        } catch {
            log.error("watch context: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The watch asks the phone to approve its Quick Connect code.
    fileprivate func approve(code: String) async -> Bool {
        guard let client = app?.client, app?.user != nil else { return false }
        do {
            try await client.quickConnectAuthorize(code: code)
            log.info("approved watch quick connect code")
            return true
        } catch {
            log.error("approve: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

extension PhoneWatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.lastPushed = nil; self.push() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let code = message["approveQuickConnect"] as? String else { replyHandler(["ok": false]); return }
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            let ok = await self.approve(code: code)
            reply(["ok": ok])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let code = userInfo["approveQuickConnect"] as? String else { return }
        Task { @MainActor in _ = await self.approve(code: code) }
    }
}
