import Foundation
import StoreKit

struct WalletActivityEntry: Codable, Identifiable {
    let id: String
    let coins: Int
    let createdAt: Date
}

#if DEBUG && targetEnvironment(simulator)
import CryptoKit
import Security

@MainActor
enum SimulatorPurchaseProof {
    private(set) static var enabled = ProcessInfo.processInfo.environment["KILI_XCODE_STORE"] == "1"
    static let bundleID = "app.kili.ios"

    static func detectStore() async {
        guard !enabled, ProcessInfo.processInfo.environment["KILI_XCODE_STORE"] == nil,
              let result = try? await AppTransaction.shared, case let .verified(app) = result,
              app.bundleID == bundleID else { return }
        enabled = app.environment == .xcode
    }

    private static func deviceKey() throws -> P256.Signing.PrivateKey {
        guard Bundle.main.bundleIdentifier == bundleID else { throw KiliFailure("This installation cannot verify purchases.") }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: bundleID + ".wallet.simulator",
                                   kSecAttrAccount as String: "signing-key-v1"]
        var read = query
        read[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data { return try P256.Signing.PrivateKey(rawRepresentation: data) }
        guard status == errSecItemNotFound else { throw KiliFailure("The purchase signing key could not be read.") }
        let key = P256.Signing.PrivateKey()
        var record = query
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        record[kSecValueData as String] = key.rawRepresentation
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else { throw KiliFailure("The purchase signing key could not be saved.") }
        return key
    }

    static func checkoutIdentity() throws -> [String: String] {
        ["publicKey": try deviceKey().publicKey.x963Representation.base64EncodedString(), "bundleID": bundleID]
    }

    static func prepareEnrollment(owner: UUID) throws {
        var identity = try checkoutIdentity()
        identity["actor"] = owner.wire
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try JSONEncoder().encode(identity).write(to: dir.appendingPathComponent("WalletEnrollment.json"), options: .atomic)
    }

    private static func milliseconds(_ date: Date) -> String {
        String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }

    private static func signedFields(_ tx: StoreKit.Transaction, pack: CoinPack, owner: UUID) throws -> [String: String] {
        guard tx.appAccountToken == owner, tx.environment == .xcode, tx.appBundleID == bundleID,
              tx.productType == .consumable, tx.ownershipType == .purchased, tx.productID == pack.productID,
              tx.purchasedQuantity == 1, tx.revocationDate == nil else { throw KiliFailure("This purchase could not be verified for your account.") }
        let key = try deviceKey()
        let id = String(tx.id)
        let time = milliseconds(tx.purchaseDate)
        let payload = ["kili-wallet-xcode-v1", bundleID, owner.wire, pack.productID, id, time].joined(separator: "\n")
        let signature = try key.signature(for: Data(payload.utf8)).rawRepresentation
        return ["action": "verifySimulator", "bundleID": bundleID, "productID": pack.productID, "transactionID": id,
                "publicKey": key.publicKey.x963Representation.base64EncodedString(),
                "purchasedAtMS": time, "signature": signature.base64EncodedString()]
    }

    static func pending(id: String, pack: CoinPack, owner: UUID) async throws -> [String: String] {
        for await result in StoreKit.Transaction.unfinished {
            if case let .verified(tx) = result, String(tx.id) == id {
                return try signedFields(tx, pack: pack, owner: owner)
            }
        }
        throw KiliFailure("The store has not verified this purchase yet.")
    }

    static func reconcile(owner: UUID, packs: [CoinPack], deliver: ([String: String]) async throws -> Void) async throws {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let file = root.appendingPathComponent("XcodeWallets").appendingPathComponent(owner.uuidString + ".json")
        let records: [WalletActivityEntry]
        do { records = try JSONDecoder().decode([WalletActivityEntry].self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        let preference = "wallet.hostedDeliveries." + owner.wire
        var remaining = Set(records.map(\.id)).subtracting(UserDefaults.standard.stringArray(forKey: preference) ?? [])
        guard !remaining.isEmpty else { return }
        for await result in StoreKit.Transaction.all {
            guard case let .verified(tx) = result, tx.appAccountToken == owner, tx.environment == .xcode else { continue }
            let id = "\(tx.id)/\(milliseconds(tx.purchaseDate))"
            guard remaining.contains(id), let pack = packs.first(where: { $0.productID == tx.productID }),
                  records.contains(where: { $0.id == id && $0.coins == pack.coins }) else { continue }
            try await deliver(signedFields(tx, pack: pack, owner: owner))
            var completed = Set(UserDefaults.standard.stringArray(forKey: preference) ?? [])
            completed.insert(id)
            UserDefaults.standard.set(Array(completed), forKey: preference)
            remaining.remove(id)
        }
        guard remaining.isEmpty else { throw KiliFailure("Some previous purchases are awaiting verification. Pull down in your wallet to retry.") }
    }
}
#endif

@MainActor
final class PurchaseReceiptReader: NSObject, SKRequestDelegate {
  private var active: SKReceiptRefreshRequest?
  private var waiters: [CheckedContinuation<Data, Error>] = []
  private var timeout: Task<Void, Never>?

  private func file() -> Data? {
    guard let url = Bundle.main.appStoreReceiptURL, let data = try? Data(contentsOf: url),
          !data.isEmpty else { return nil }
    return data
  }

  func read(forceRefresh: Bool = false) async throws -> Data {
    if !forceRefresh, let data = file() { return data }
    return try await withCheckedThrowingContinuation { continuation in
      waiters.append(continuation)
      guard active == nil else { return }
      let request = SKReceiptRefreshRequest()
      active = request
      request.delegate = self
      request.start()
      timeout = Task {
        try? await Task.sleep(for: .seconds(30))
        guard !Task.isCancelled, active === request else { return }
        request.cancel()
        finish(request, error: KiliFailure("The receipt refresh timed out."))
      }
    }
  }

  nonisolated func requestDidFinish(_ request: SKRequest) {
    Task { @MainActor in finish(request, error: nil) }
  }
  nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
    Task { @MainActor in finish(request, error: error) }
  }

  private func finish(_ request: SKRequest, error: Error?) {
    guard active === request else { return }
    active = nil
    timeout?.cancel()
    let pending = waiters
    waiters.removeAll()
    let data = file()
    for waiter in pending {
      if let error { waiter.resume(throwing: error) }
      else if let data { waiter.resume(returning: data) }
      else { waiter.resume(throwing: KiliFailure("The App Store receipt is unavailable.")) }
    }
  }
}
