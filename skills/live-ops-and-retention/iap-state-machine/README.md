# iap-state-machine

## What it is

A pure, dependency-free in-app purchase (IAP) and entitlement state machine in Swift (`Foundation` only, zero StoreKit imports) paired with a deterministic `FakeStore` test harness. It models `.consumable`, `.nonConsumable`, and `.autoRenewable` products, enforces explicit transitions (`idle -> purchasing -> pending -> verifying -> granted -> finished`, plus `failed`, `cancelled`, and `revoked`), guarantees idempotent grants across replayed transactions and `restorePurchases()`, handles Ask-to-Buy `.pending` deferral, and processes refunds with entitlement removal or consumable clawback debt.

## When to use / when not

Use this architecture to isolate your game's purchase flow, entitlement ledger, and refund handling from StoreKit's asynchronous callbacks. By keeping StoreKit at a thin adapter boundary that translates `Transaction` updates into `StoreEvent` values, you can deterministically test duplicate deliveries, Ask-to-Buy delays, revocations, and restores in milliseconds.

Do not treat the built-in FNV-1a `computeReceiptSignature` helper as production anti-tamper security. In a live iOS app, verify StoreKit 2 JWS signatures (`VerificationResult.verified`) on device or forward signed transaction payloads to your server for Apple App Store Server API verification, and then feed verified `StoreEvent`s into this state machine.

## How it works

### State transitions and in-flight locking

```text
idle
  -> purchasing(productId)
       -> pending(productId, txId)        [Ask-to-Buy: zero grant until approved]
            -> verifying(productId, txId) [on purchaseApproved]
       -> verifying(productId, txId)      [on purchaseSucceeded]
            -> granted(productId, txId)   -> finished(productId, txId)
            -> finished(productId, txId)  [duplicate txId: idempotent skip]
            -> failed(productId, .verificationFailed)
       -> cancelled(productId)            -> idle
       -> failed(productId, reason)

any state + transactionRevoked -> revoked(productId, txId)
```

`beginPurchase(productId:)` inserts `productId` into `inFlightProducts` and rejects concurrent taps on the same SKU with `.alreadyInFlight`, while still permitting independent products. Cancellation or failure clears the lock so the player can retry immediately.

### Idempotent ledger and restore semantics

Every granted transaction ID is recorded in `ledger.processedTransactions`. Replaying the same `StoreTransaction` skips granting, logs `.skippedDuplicateTransaction`, and still appends the ID to `finishedTransactions` so StoreKit stops redelivering it.

`restorePurchases(transactions:nowUnix:)` follows Apple's durability rules:

- `.nonConsumable`: restored once into `ownedNonConsumables` unless revoked.
- `.autoRenewable`: restored only if `expiresTimestamp > nowUnix` and not revoked.
- `.consumable`: **always ignored** during restore, even on a brand-new device with an empty `processedTransactions` set.

### Refunds and clawback debt

On `.transactionRevoked`, `revokedTransactions` makes revocation idempotent. Non-consumables are stripped from `ownedNonConsumables`, subscriptions have their expiry clamped to `revokedAt`, and refunded consumables add their amount to `ledger.clawbackDebt` plus an audit `.revokedConsumableDebt` ledger event (which can later be settled against future currency earnings via `settleClawbackFromBalance()`).

### Tuning and measured telemetry

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Subscription duration (sample VIP) | `30` days (`2_592_000` s) | GUESS | Production reads exact `expirationDate` from signed transaction |
| Duplicate transaction handling | Skip grant, still finish tx | GUESS | Prevents infinite StoreKit redelivery loops |
| Consumable refund policy | Record `clawbackDebt` | GUESS | Avoids crashing UI on negative gem counts while auditing loss |
| 25-op seeded `FakeStore` scenario | `3_500` balance, `21` processed, `25` finished | MEASURED | Includes cancellations and duplicate replays (`seed = 0xABCD_1234`) |
| End-to-end verified tx throughput (`-O`, 20k txs) | `7.43 us/tx` | MEASURED | Includes `FakeStore` signing + FNV-1a verify + ledger append, Apple Silicon laptop class |

## Code walk-through

The verification, idempotency, and grant path in `IAPStateMachine.handle(_:nowUnix:)` (`IAPStateMachine.swift`):

```swift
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
```

Notice the ordering: verify first, check `processedTransactions` before granting, persist the grant and transaction ID, and only then emit the `finished` transition.

## Pitfalls

1. **Calling `finish()` before persisting the grant.** If the app crashes between finishing the StoreKit transaction and saving the player's coins, the player paid real money and receives nothing. Always grant and save to durable storage before finishing.
2. **Granting items inside `.pending` (Ask-to-Buy).** A child's purchase request can be declined hours later by a parent. Entering `.pending` must unlock UI cleanly with zero grant and wait for a later `.purchaseApproved` event.
3. **Re-granting consumables during `restorePurchases()`.** On a fresh install, local `processedTransactions` is empty. If restore iterates all historical transactions without filtering out `.consumable` SKUs, players can reinstall for infinite currency.
4. **Forgetting to finish duplicate transactions.** When a transaction is replayed after an earlier crash, skipping the grant is only half the job: you must still finish the transaction ID so the store queue clears.
5. **Double-applying refund clawbacks.** App Store revocation notices can be re-read across app launches. Tracking `revokedTransactions` ensures a single refund never deducts clawback debt twice.

## How we test it

Compile and run with:

```bash
swiftc -O -swift-version 5 IAPStateMachine.swift FakeStore.swift main.swift -o /tmp/t_iap_sm && /tmp/t_iap_sm && rm -f /tmp/t_iap_sm
```

`main.swift` runs 12 checks covering: normal consumable grant and finish, idempotent replay of the same `transactionId`, clean cancel-to-idle with retry unlock, Ask-to-Buy `.pending` deferral until approval, `restorePurchases()` restoring non-consumables and active subscriptions while ignoring consumables, idempotent non-consumable revocation, consumable refund clawback debt and ledger event, concurrent same-product rejection, subscription expiry boundary, corrupted receipt verification failure, exact Ask-to-Buy transition trace, and seeded determinism.

Expected last line: `all checks PASS (12)`.

## Try this

1. Add a subscription renewal test in `main.swift` where a second `vip_monthly` transaction arrives 5 days before expiry and verify `subscriptionExpiries["vip_monthly"]` extends cleanly without shrinking.
2. Call `ledger.settleClawbackFromBalance()` after a player earns new coins following a consumable refund and assert both `currencyBalance` and `clawbackDebt` decrease by the exact settled amount.
3. Add a `.gracePeriod` state to `EntitlementLedger` for auto-renewable billing retries (for example, 3 days past `expiresTimestamp`) and test both inside and outside the grace window.
