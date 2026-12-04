import Foundation
import MultipeerConnectivity
import Observation
import UIKit

/// Nearby sync over Bluetooth and peer-to-peer Wi-Fi (MultipeerConnectivity). No internet
/// or server is involved. Phones advertise their household id and only list, invite or
/// accept phones that advertise the same id. A received ledger is held as `incoming`
/// until the user accepts it in the preview sheet.
@MainActor
@Observable
final class PeerSyncService: NSObject {
    static let serviceType = "hh-ledger"

    struct NearbyPeer: Identifiable, Hashable {
        var peerID: MCPeerID
        var memberName: String
        var state: MCSessionState
        var id: MCPeerID { peerID }

        static func == (a: NearbyPeer, b: NearbyPeer) -> Bool { a.peerID == b.peerID && a.state == b.state }
        func hash(into h: inout Hasher) { h.combine(peerID) }
    }

    struct Incoming: Identifiable {
        let id = UUID()
        var bundle: SyncBundle
        var fromPeer: MCPeerID
    }

    private(set) var peers: [NearbyPeer] = []
    private(set) var isRunning = false
    private(set) var status = "Not searching"
    var incoming: Incoming?
    var lastError: String?
    /// The Sync screen presents incoming previews itself while it is open.
    var isSyncScreenVisible = false

    @ObservationIgnored private var householdID: HouseholdID = ""
    @ObservationIgnored private var myPeerID: MCPeerID?
    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?

    func start(householdID: HouseholdID, memberName: String) {
        if isRunning && householdID == self.householdID { return }
        stop()
        self.householdID = householdID
        let peer = MCPeerID(displayName: Self.safeDisplayName("\(memberName) · \(UIDevice.current.model)"))
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        let info = ["hh": householdID, "name": String(memberName.prefix(40))]
        let advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: info, serviceType: Self.serviceType)
        advertiser.delegate = self
        let browser = MCNearbyServiceBrowser(peer: peer, serviceType: Self.serviceType)
        browser.delegate = self
        myPeerID = peer
        self.session = session
        self.advertiser = advertiser
        self.browser = browser
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
        isRunning = true
        status = "Looking for household members nearby…"
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        peers = []
        isRunning = false
        status = "Not searching"
    }

    func connect(_ peer: NearbyPeer) {
        guard let session, let browser else { return }
        browser.invitePeer(peer.peerID, to: session, withContext: Data(householdID.utf8), timeout: 30)
        update(peer.peerID) { $0.state = .connecting }
    }

    /// Sends this phone's whole ledger. The other phone shows a preview and asks before applying it.
    func send(_ bundle: SyncBundle, to peer: MCPeerID) {
        guard let session else { return }
        do {
            try session.send(try bundle.encoded(), toPeers: [peer], with: .reliable)
            status = "Sent to \(displayName(peer)). Waiting for them to accept."
        } catch {
            lastError = "Couldn't send: \(error.localizedDescription)"
        }
    }

    func displayName(_ peer: MCPeerID) -> String {
        peers.first { $0.peerID == peer }?.memberName ?? peer.displayName
    }

    /// MCPeerID display names must be at most 63 bytes of UTF-8.
    private static func safeDisplayName(_ name: String) -> String {
        var result = ""
        for ch in name {
            if result.utf8.count + String(ch).utf8.count > 60 { break }
            result.append(ch)
        }
        return result.isEmpty ? "Household member" : result
    }

    private func update(_ peer: MCPeerID, _ change: (inout NearbyPeer) -> Void) {
        guard let i = peers.firstIndex(where: { $0.peerID == peer }) else { return }
        change(&peers[i])
    }
}

extension PeerSyncService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            // Only phones that belong to the same household are shown.
            guard info?["hh"] == self.householdID, !self.peers.contains(where: { $0.peerID == peerID }) else { return }
            self.peers.append(NearbyPeer(peerID: peerID, memberName: info?["name"] ?? peerID.displayName, state: .notConnected))
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            if let i = self.peers.firstIndex(where: { $0.peerID == peerID }), self.peers[i].state != .connected {
                self.peers.remove(at: i)
            }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.lastError = "Nearby search failed: \(error.localizedDescription)" }
    }
}

extension PeerSyncService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        Task { @MainActor in
            // Connecting only opens the channel. Data is still previewed and accepted by the user.
            let matches = context.map { String(decoding: $0, as: UTF8.self) } == self.householdID
            invitationHandler(matches, matches ? self.session : nil)
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.lastError = "Couldn't make this phone visible: \(error.localizedDescription)" }
    }
}

extension PeerSyncService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            if self.peers.contains(where: { $0.peerID == peerID }) {
                self.update(peerID) { $0.state = state }
            } else if state != .notConnected {
                self.peers.append(NearbyPeer(peerID: peerID, memberName: peerID.displayName, state: state))
            }
            switch state {
            case .connected: self.status = "Connected to \(self.displayName(peerID))"
            case .notConnected: self.status = "Disconnected from \(self.displayName(peerID))"
            default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            do {
                let bundle = try SyncBundle.decode(data)
                guard bundle.householdID == self.householdID else {
                    throw SyncError.wrongHousehold(expected: self.householdID, got: bundle.householdID)
                }
                self.incoming = Incoming(bundle: bundle, fromPeer: peerID)
                self.status = "Received changes from \(bundle.senderName)"
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
