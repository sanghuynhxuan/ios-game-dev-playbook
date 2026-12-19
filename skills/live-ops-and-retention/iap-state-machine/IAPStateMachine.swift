import Foundation

public enum ProductKind: Equatable {
    case consumable(currencyAmount: Int)
    case nonConsumable
    case autoRenewable(durationSeconds: Int64)
}

public struct ProductDefinition: Equatable {
    public let productId: String
    public let kind: ProductKind
    public let priceCents: Int

    public init(productId: String, kind: ProductKind, priceCents: Int) {
        self.productId = productId
        self.kind = kind
        self.priceCents = priceCents
    }
}

public enum PurchaseFailureReason: Equatable, CustomStringConvertible {
    case unknownProduct
    case alreadyInFlight
    case paymentDeclined
    case networkUnavailable
    case verificationFailed

    public var description: String {
        switch self {
        case .unknownProduct: return "unknownProduct"
        case .alreadyInFlight: return "alreadyInFlight"
        case .paymentDeclined: return "paymentDeclined"
        case .networkUnavailable: return "networkUnavailable"
        case .verificationFailed: return "verificationFailed"
        }
    }
}

public enum PurchaseState: Equatable {
    case idle
    case purchasing(productId: String)
    case pending(productId: String, transactionId: String)
    case verifying(productId: String, transactionId: String)
    case granted(productId: String, transactionId: String)
    case finished(productId: String, transactionId: String)
    case failed(productId: String, reason: PurchaseFailureReason)
    case cancelled(productId: String)
    case revoked(productId: String, transactionId: String)
}

public struct StoreTransaction: Equatable {
    public let transactionId: String
    public let productId: String
    public let purchaseTimestamp: Int64
    public let expiresTimestamp: Int64?
    public let receiptSignature: String

    public init(
        transactionId: String,
        productId: String,
        purchaseTimestamp: Int64,
        expiresTimestamp: Int64? = nil,
        receiptSignature: String
    ) {
        self.transactionId = transactionId
        self.productId = productId
        self.purchaseTimestamp = purchaseTimestamp
        self.expiresTimestamp = expiresTimestamp
        self.receiptSignature = receiptSignature
    }
}

public enum StoreEvent: Equatable {
    case purchaseSucceeded(StoreTransaction)
    case purchasePending(productId: String, transactionId: String)
    case purchaseApproved(StoreTransaction)
    case purchaseCancelled(productId: String)
    case purchaseFailed(productId: String, reason: PurchaseFailureReason)
    case transactionRevoked(transactionId: String, productId: String, revokedAt: Int64)
}

public enum LedgerEvent: Equatable {
    case grantedConsumable(transactionId: String, productId: String, amount: Int)
    case grantedNonConsumable(transactionId: String, productId: String)
    case grantedSubscription(transactionId: String, productId: String, expiresAt: Int64)
    case skippedDuplicateTransaction(transactionId: String)
    case revokedNonConsumable(transactionId: String, productId: String)
    case revokedConsumableDebt(transactionId: String, productId: String, amount: Int)
    case revokedSubscription(transactionId: String, productId: String, revokedAt: Int64)
}

public struct EntitlementLedger: Equatable {
    public var currencyBalance: Int
    public var clawbackDebt: Int
    public var ownedNonConsumables: Set<String>
    public var subscriptionExpiries: [String: Int64]
    public var processedTransactions: Set<String>
    public var revokedTransactions: Set<String>
    public var events: [LedgerEvent]

    public init(
        currencyBalance: Int = 0,
        clawbackDebt: Int = 0,
        ownedNonConsumables: Set<String> = [],
        subscriptionExpiries: [String: Int64] = [:],
        processedTransactions: Set<String> = [],
        revokedTransactions: Set<String> = [],
        events: [LedgerEvent] = []
    ) {
        self.currencyBalance = currencyBalance
        self.clawbackDebt = clawbackDebt
        self.ownedNonConsumables = ownedNonConsumables
        self.subscriptionExpiries = subscriptionExpiries
        self.processedTransactions = processedTransactions
        self.revokedTransactions = revokedTransactions
        self.events = events
    }

    public func isSubscriptionActive(_ productId: String, at nowUnix: Int64) -> Bool {
        guard let expiry = subscriptionExpiries[productId] else { return false }
        return expiry > nowUnix
    }

    public mutating func settleClawbackFromBalance() -> Int {
        let settled = min(currencyBalance, clawbackDebt)
        currencyBalance -= settled
        clawbackDebt -= settled
        return settled
    }
}

public struct RestoreSummary: Equatable {
    public let restoredNonConsumables: Int
    public let restoredSubscriptions: Int
    public let ignoredConsumables: Int
    public let ignoredRevokedOrExpired: Int
}

public enum BeginPurchaseResult: Equatable {
    case started(PurchaseState)
    case rejected(PurchaseFailureReason)
}

/// Pure, StoreKit-free receipt signature helper (FNV-1a 64-bit over transaction fields + shared secret).
public func computeReceiptSignature(
    transactionId: String,
    productId: String,
    purchaseTimestamp: Int64,
    secret: String
) -> String {
    let payload = "\(transactionId)|\(productId)|\(purchaseTimestamp)|\(secret)"
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in payload.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x100000001b3
    }
    return String(format: "%016llx", hash)
}

public struct IAPStateMachine {
    public let catalog: [String: ProductDefinition]
    public let verificationSecret: String

    public private(set) var state: PurchaseState = .idle
    public private(set) var ledger: EntitlementLedger
    public private(set) var inFlightProducts: Set<String> = []
    public private(set) var pendingTransactionByProduct: [String: String] = [:]
    public private(set) var finishedTransactions: [String] = []
    public private(set) var transitionHistory: [PurchaseState] = [.idle]

    public init(
        products: [ProductDefinition],
        verificationSecret: String = "demo_receipt_key",
        ledger: EntitlementLedger = EntitlementLedger()
    ) {
        var map: [String: ProductDefinition] = [:]
        for p in products {
            map[p.productId] = p
        }
        self.catalog = map
        self.verificationSecret = verificationSecret
        self.ledger = ledger
    }

    private mutating func transition(to next: PurchaseState) {
        state = next
        transitionHistory.append(next)
    }

    /// Starts a purchase flow (`idle -> purchasing`) while blocking concurrent duplicate purchases of the same product.
    public mutating func beginPurchase(productId: String) -> BeginPurchaseResult {
        guard catalog[productId] != nil else {
            return .rejected(.unknownProduct)
        }
        if inFlightProducts.contains(productId) || pendingTransactionByProduct[productId] != nil {
            return .rejected(.alreadyInFlight)
        }
        inFlightProducts.insert(productId)
        transition(to: .purchasing(productId: productId))
        return .started(state)
    }

    /// Processes an asynchronous store event and updates entitlements idempotently.
    @discardableResult
    public mutating func handle(_ event: StoreEvent, nowUnix: Int64) -> PurchaseState {
        switch event {
        case .purchasePending(let productId, let transactionId):
            inFlightProducts.remove(productId)
            pendingTransactionByProduct[productId] = transactionId
            transition(to: .pending(productId: productId, transactionId: transactionId))
            return state

        case .purchaseCancelled(let productId):
            inFlightProducts.remove(productId)
            pendingTransactionByProduct.removeValue(forKey: productId)
            transition(to: .cancelled(productId: productId))
            transition(to: .idle)
            return state

        case .purchaseFailed(let productId, let reason):
            inFlightProducts.remove(productId)
            pendingTransactionByProduct.removeValue(forKey: productId)
            transition(to: .failed(productId: productId, reason: reason))
            return state

        case .purchaseSucceeded(let tx), .purchaseApproved(let tx):
            inFlightProducts.remove(tx.productId)
            pendingTransactionByProduct.removeValue(forKey: tx.productId)

            guard let product = catalog[tx.productId] else {
                transition(to: .failed(productId: tx.productId, reason: .unknownProduct))
                return state
            }

            transition(to: .verifying(productId: tx.productId, transactionId: tx.transactionId))

            let expectedSig = computeReceiptSignature(
                transactionId: tx.transactionId,
                productId: tx.productId,
                purchaseTimestamp: tx.purchaseTimestamp,
                secret: verificationSecret
            )
            guard tx.receiptSignature == expectedSig else {
                transition(to: .failed(productId: tx.productId, reason: .verificationFailed))
                return state
            }

            // Idempotency check: never grant the same transactionId twice.
            if ledger.processedTransactions.contains(tx.transactionId) {
                ledger.events.append(.skippedDuplicateTransaction(transactionId: tx.transactionId))
                finishedTransactions.append(tx.transactionId)
                transition(to: .finished(productId: tx.productId, transactionId: tx.transactionId))
                return state
            }

            applyGrant(product: product, transaction: tx)
            ledger.processedTransactions.insert(tx.transactionId)
            transition(to: .granted(productId: tx.productId, transactionId: tx.transactionId))
            finishedTransactions.append(tx.transactionId)
            transition(to: .finished(productId: tx.productId, transactionId: tx.transactionId))
            return state

        case .transactionRevoked(let transactionId, let productId, let revokedAt):
            inFlightProducts.remove(productId)
            pendingTransactionByProduct.removeValue(forKey: productId)

            guard let product = catalog[productId] else {
                transition(to: .failed(productId: productId, reason: .unknownProduct))
                return state
            }
            // Idempotent revocation guard: do not double-charge clawback debt on replayed notices.
            if ledger.revokedTransactions.contains(transactionId) {
                transition(to: .revoked(productId: productId, transactionId: transactionId))
                return state
            }
            ledger.revokedTransactions.insert(transactionId)

            switch product.kind {
            case .nonConsumable:
                ledger.ownedNonConsumables.remove(productId)
                ledger.events.append(.revokedNonConsumable(transactionId: transactionId, productId: productId))
            case .consumable(let amount):
                ledger.clawbackDebt += amount
                ledger.events.append(
                    .revokedConsumableDebt(transactionId: transactionId, productId: productId, amount: amount)
                )
            case .autoRenewable:
                ledger.subscriptionExpiries[productId] = min(
                    ledger.subscriptionExpiries[productId] ?? revokedAt,
                    revokedAt
                )
                ledger.events.append(
                    .revokedSubscription(transactionId: transactionId, productId: productId, revokedAt: revokedAt)
                )
            }
            transition(to: .revoked(productId: productId, transactionId: transactionId))
            return state
        }
    }

    /// Restores durable purchases (non-consumables & active subscriptions) without ever re-granting consumables.
    public mutating func restorePurchases(
        transactions: [StoreTransaction],
        nowUnix: Int64
    ) -> RestoreSummary {
        var restoredNonConsumables = 0
        var restoredSubscriptions = 0
        var ignoredConsumables = 0
        var ignoredRevokedOrExpired = 0

        for tx in transactions {
            guard let product = catalog[tx.productId] else { continue }
            let expectedSig = computeReceiptSignature(
                transactionId: tx.transactionId,
                productId: tx.productId,
                purchaseTimestamp: tx.purchaseTimestamp,
                secret: verificationSecret
            )
            guard tx.receiptSignature == expectedSig else { continue }
            if ledger.revokedTransactions.contains(tx.transactionId) {
                ignoredRevokedOrExpired += 1
                continue
            }

            switch product.kind {
            case .consumable:
                // Consumables are never re-granted by restorePurchases().
                ignoredConsumables += 1
            case .nonConsumable:
                if !ledger.ownedNonConsumables.contains(tx.productId) {
                    ledger.ownedNonConsumables.insert(tx.productId)
                    ledger.events.append(.grantedNonConsumable(transactionId: tx.transactionId, productId: tx.productId))
                    restoredNonConsumables += 1
                }
                ledger.processedTransactions.insert(tx.transactionId)
            case .autoRenewable(let duration):
                let expiry = tx.expiresTimestamp ?? (tx.purchaseTimestamp + duration)
                if expiry > nowUnix {
                    let current = ledger.subscriptionExpiries[tx.productId] ?? 0
                    if expiry > current {
                        ledger.subscriptionExpiries[tx.productId] = expiry
                        ledger.events.append(
                            .grantedSubscription(transactionId: tx.transactionId, productId: tx.productId, expiresAt: expiry)
                        )
                        restoredSubscriptions += 1
                    }
                    ledger.processedTransactions.insert(tx.transactionId)
                } else {
                    ignoredRevokedOrExpired += 1
                }
            }
        }

        return RestoreSummary(
            restoredNonConsumables: restoredNonConsumables,
            restoredSubscriptions: restoredSubscriptions,
            ignoredConsumables: ignoredConsumables,
            ignoredRevokedOrExpired: ignoredRevokedOrExpired
        )
    }

    private mutating func applyGrant(product: ProductDefinition, transaction: StoreTransaction) {
        switch product.kind {
        case .consumable(let amount):
            ledger.currencyBalance += amount
            ledger.events.append(
                .grantedConsumable(transactionId: transaction.transactionId, productId: product.productId, amount: amount)
            )
        case .nonConsumable:
            ledger.ownedNonConsumables.insert(product.productId)
            ledger.events.append(
                .grantedNonConsumable(transactionId: transaction.transactionId, productId: product.productId)
            )
        case .autoRenewable(let duration):
            let expiry = transaction.expiresTimestamp ?? (transaction.purchaseTimestamp + duration)
            let previous = ledger.subscriptionExpiries[product.productId] ?? 0
            let effective = max(previous, expiry)
            ledger.subscriptionExpiries[product.productId] = effective
            ledger.events.append(
                .grantedSubscription(
                    transactionId: transaction.transactionId,
                    productId: product.productId,
                    expiresAt: effective
                )
            )
        }
    }
}
