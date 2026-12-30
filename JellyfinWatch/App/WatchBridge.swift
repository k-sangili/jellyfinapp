import Foundation
import WatchConnectivity
import os

private let log = Logger(subsystem: "com.kamesh.lumijelly.watch", category: "bridge")

/// Receives the iPhone's server addresses and asks the phone to approve this watch's Quick Connect code.
@MainActor
final class WatchBridge: NSObject {
    static let shared = WatchBridge()
    private weak var model: WatchModel?
    private(set) var setup: WatchSetup?

    func attach(_ model: WatchModel) {
        self.model = model
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Asks the iPhone (which is signed in) to approve `code`. Falls back to a queued transfer
    /// when the phone isn't reachable right now; the watch keeps polling either way.
    func requestApproval(code: String) {
        let s = WCSession.default
        guard s.activationState == .activated else { return }
        let msg = ["approveQuickConnect": code]
        if s.isReachable {
            s.sendMessage(msg, replyHandler: { reply in
                log.info("phone approval reply: \(String(describing: reply["ok"]), privacy: .public)")
            }, errorHandler: { error in
                log.error("sendMessage: \(error.localizedDescription, privacy: .public); queueing")
                s.transferUserInfo(msg)
            })
        } else {
            s.transferUserInfo(msg)
        }
    }

    fileprivate func received(_ context: [String: Any]) {
        guard let data = context["setup"] as? Data, let setup = try? JSONDecoder().decode(WatchSetup.self, from: data) else { return }
        self.setup = setup
        log.info("phone setup: signedIn=\(setup.signedIn) addresses=\(setup.addresses.count)")
        Task { await model?.adopt(setup) }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        nonisolated(unsafe) let c = ctx
        Task { @MainActor in if !c.isEmpty { self.received(c) } }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        nonisolated(unsafe) let c = applicationContext
        Task { @MainActor in self.received(c) }
    }
}
