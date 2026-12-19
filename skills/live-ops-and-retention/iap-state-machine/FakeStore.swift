import Foundation

public struct SplitMix64 {
    public var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

public enum FakeStoreOutcome: Equatable {
    case succeed
    case pendingAskToBuy
    case cancel
    case fail(PurchaseFailureReason)
    case corruptedSignature
}

/// Deterministic store test double (zero StoreKit dependency) for driving IAPStateMachine tests.
public struct FakeStore {
    public let catalog: [String: ProductDefinition]
    public let signingSecret: String
    public var scriptedOutcomes: [String: FakeStoreOutcome] = [:]

    private var rng: SplitMix64
    private var nextSequence: Int = 1
    public private(set) var pendingTransactions: [String: StoreTransaction] = [:]
    public private(set) var purchaseHistory: [StoreTransaction] = []

    public init(
        products: [ProductDefinition],
        signingSecret: String = "demo_receipt_key",
        seed: UInt64 = 0x5708_E123
    ) {
        var map: [String: ProductDefinition] = [:]
        for p in products {
            map[p.productId] = p
        }
        self.catalog = map
        self.signingSecret = signingSecret
        self.rng = SplitMix64(seed: seed)
    }

    private mutating func makeTransaction(productId: String, nowUnix: Int64, corruptSig: Bool = false) -> StoreTransaction {
        let token = rng.next() & 0xffff_ffff
        let txId = String(format: "tx_%04d_%08llx", nextSequence, token)
        nextSequence += 1

        var expiry: Int64? = nil
        if let product = catalog[productId], case .autoRenewable(let duration) = product.kind {
            expiry = nowUnix + duration
        }
        let sig = corruptSig
            ? "0000000000000000"
            : computeReceiptSignature(
                transactionId: txId,
                productId: productId,
                purchaseTimestamp: nowUnix,
                secret: signingSecret
            )
        return StoreTransaction(
            transactionId: txId,
            productId: productId,
            purchaseTimestamp: nowUnix,
            expiresTimestamp: expiry,
            receiptSignature: sig
        )
    }

    public mutating func submitPurchase(productId: String, nowUnix: Int64) -> StoreEvent {
        guard catalog[productId] != nil else {
            return .purchaseFailed(productId: productId, reason: .unknownProduct)
        }
        let outcome = scriptedOutcomes[productId] ?? .succeed
        switch outcome {
        case .succeed:
            let tx = makeTransaction(productId: productId, nowUnix: nowUnix)
            purchaseHistory.append(tx)
            return .purchaseSucceeded(tx)
        case .pendingAskToBuy:
            let tx = makeTransaction(productId: productId, nowUnix: nowUnix)
            pendingTransactions[tx.transactionId] = tx
            return .purchasePending(productId: productId, transactionId: tx.transactionId)
        case .cancel:
            return .purchaseCancelled(productId: productId)
        case .fail(let reason):
            return .purchaseFailed(productId: productId, reason: reason)
        case .corruptedSignature:
            let tx = makeTransaction(productId: productId, nowUnix: nowUnix, corruptSig: true)
            return .purchaseSucceeded(tx)
        }
    }

    public mutating func approvePending(transactionId: String) -> StoreEvent? {
        guard let tx = pendingTransactions.removeValue(forKey: transactionId) else {
            return nil
        }
        purchaseHistory.append(tx)
        return .purchaseApproved(tx)
    }

    public func revoke(transaction: StoreTransaction, at revokedAt: Int64) -> StoreEvent {
        .transactionRevoked(
            transactionId: transaction.transactionId,
            productId: transaction.productId,
            revokedAt: revokedAt
        )
    }
}
