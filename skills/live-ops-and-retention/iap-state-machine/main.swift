import Foundation

private var checkCount = 0

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checkCount += 1
    if !condition() {
        fputs("FAIL [\(checkCount)]: \(message)\n", stderr)
        exit(1)
    }
}

private let daySec: Int64 = 86_400
private let baseUnix: Int64 = 1_767_571_200

private let sampleCatalog: [ProductDefinition] = [
    ProductDefinition(productId: "gems_500", kind: .consumable(currencyAmount: 500), priceCents: 499),
    ProductDefinition(productId: "remove_ads", kind: .nonConsumable, priceCents: 299),
    ProductDefinition(productId: "vip_monthly", kind: .autoRenewable(durationSeconds: 30 * daySec), priceCents: 999)
]

// 1. Normal consumable purchase grants currency once, finishes transaction, and follows exact state path.
do {
    var store = FakeStore(products: sampleCatalog)
    var iap = IAPStateMachine(products: sampleCatalog)
    let started = iap.beginPurchase(productId: "gems_500")
    let event = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    let finalState = iap.handle(event, nowUnix: baseUnix)
    if case .purchaseSucceeded(let tx) = event {
        check(
            started == .started(.purchasing(productId: "gems_500"))
                && finalState == .finished(productId: "gems_500", transactionId: tx.transactionId)
                && iap.ledger.currencyBalance == 500
                && iap.finishedTransactions == [tx.transactionId],
            "normal consumable purchase must grant 500 currency once and finish"
        )
    } else {
        check(false, "expected purchaseSucceeded event")
    }
}

// 2. Replaying the exact same transactionId is idempotent and does NOT double-grant.
do {
    var store = FakeStore(products: sampleCatalog)
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "gems_500")
    let event = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    _ = iap.handle(event, nowUnix: baseUnix)
    // Replay duplicate delivery from StoreKit queue
    _ = iap.handle(event, nowUnix: baseUnix + 10)
    check(
        iap.ledger.currencyBalance == 500 && iap.ledger.processedTransactions.count == 1
            && iap.ledger.events.contains {
                if case .skippedDuplicateTransaction = $0 { return true }
                return false
            },
        "replayed transactionId must NOT double-grant currency"
    )
}

// 3. Cancelled purchase returns cleanly to idle with zero grant and unlocks retry.
do {
    var store = FakeStore(products: sampleCatalog)
    store.scriptedOutcomes["gems_500"] = .cancel
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "gems_500")
    let cancelEvent = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    let afterCancel = iap.handle(cancelEvent, nowUnix: baseUnix)
    let inFlightCleared = iap.inFlightProducts.isEmpty
    let retryAllowed = iap.beginPurchase(productId: "gems_500")
    check(
        afterCancel == .idle && iap.ledger.currencyBalance == 0 && inFlightCleared
            && retryAllowed == .started(.purchasing(productId: "gems_500")),
        "cancelled purchase must return cleanly to idle with zero grant and allow retry"
    )
}

// 4. Ask-to-Buy pending state grants nothing until approval event arrives later.
do {
    var store = FakeStore(products: sampleCatalog)
    store.scriptedOutcomes["gems_500"] = .pendingAskToBuy
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "gems_500")
    let pendingEvent = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    let pendingState = iap.handle(pendingEvent, nowUnix: baseUnix)
    guard case .purchasePending(_, let txId) = pendingEvent else {
        check(false, "expected purchasePending event")
        exit(1)
    }
    let balanceWhilePending = iap.ledger.currencyBalance
    let approval = store.approvePending(transactionId: txId)!
    let finalState = iap.handle(approval, nowUnix: baseUnix + 3_600)
    check(
        pendingState == .pending(productId: "gems_500", transactionId: txId)
            && balanceWhilePending == 0
            && finalState == .finished(productId: "gems_500", transactionId: txId)
            && iap.ledger.currencyBalance == 500,
        "Ask-to-Buy pending state must defer grant until approval arrives"
    )
}

// 5. restorePurchases() restores non-consumables and active subscriptions without re-granting consumables.
do {
    var store = FakeStore(products: sampleCatalog)
    var device1 = IAPStateMachine(products: sampleCatalog)
    for pid in ["gems_500", "remove_ads", "vip_monthly"] {
        _ = device1.beginPurchase(productId: pid)
        let ev = store.submitPurchase(productId: pid, nowUnix: baseUnix)
        _ = device1.handle(ev, nowUnix: baseUnix)
    }

    // Fresh device with empty ledger restores from store history
    var device2 = IAPStateMachine(products: sampleCatalog)
    let summary1 = device2.restorePurchases(transactions: store.purchaseHistory, nowUnix: baseUnix + daySec)
    // Repeated restore call must remain idempotent
    let summary2 = device2.restorePurchases(transactions: store.purchaseHistory, nowUnix: baseUnix + daySec)
    check(
        summary1.restoredNonConsumables == 1 && summary1.restoredSubscriptions == 1
            && summary1.ignoredConsumables == 1
            && summary2.restoredNonConsumables == 0 && summary2.restoredSubscriptions == 0
            && device2.ledger.currencyBalance == 0
            && device2.ledger.ownedNonConsumables == ["remove_ads"]
            && device2.ledger.isSubscriptionActive("vip_monthly", at: baseUnix + daySec),
        "restorePurchases must restore non-consumables/subs once and NEVER re-grant consumables"
    )
}

// 6. Refund/revocation strips non-consumable entitlement and is idempotent on replay.
do {
    var store = FakeStore(products: sampleCatalog)
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "remove_ads")
    let buyEvent = store.submitPurchase(productId: "remove_ads", nowUnix: baseUnix)
    _ = iap.handle(buyEvent, nowUnix: baseUnix)
    guard case .purchaseSucceeded(let tx) = buyEvent else {
        check(false, "expected purchaseSucceeded")
        exit(1)
    }
    let revokeEv = store.revoke(transaction: tx, at: baseUnix + 2 * daySec)
    let stateAfterRevoke = iap.handle(revokeEv, nowUnix: baseUnix + 2 * daySec)
    let eventCountAfterFirst = iap.ledger.events.count
    _ = iap.handle(revokeEv, nowUnix: baseUnix + 2 * daySec) // replay revocation
    check(
        stateAfterRevoke == .revoked(productId: "remove_ads", transactionId: tx.transactionId)
            && !iap.ledger.ownedNonConsumables.contains("remove_ads")
            && iap.ledger.events.count == eventCountAfterFirst,
        "non-consumable revocation must strip entitlement idempotently"
    )
}

// 7. Consumable refund records clawback debt and ledger event (and can settle against balance).
do {
    var store = FakeStore(products: sampleCatalog)
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "gems_500")
    let buyEvent = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    _ = iap.handle(buyEvent, nowUnix: baseUnix)
    guard case .purchaseSucceeded(let tx) = buyEvent else {
        check(false, "expected purchaseSucceeded")
        exit(1)
    }
    let revokeEv = store.revoke(transaction: tx, at: baseUnix + daySec)
    _ = iap.handle(revokeEv, nowUnix: baseUnix + daySec)
    _ = iap.handle(revokeEv, nowUnix: baseUnix + daySec) // idempotent replay
    let hasDebtEvent = iap.ledger.events.contains(
        .revokedConsumableDebt(transactionId: tx.transactionId, productId: "gems_500", amount: 500)
    )
    check(
        iap.ledger.clawbackDebt == 500 && hasDebtEvent,
        "consumable refund must record 500 clawbackDebt and emit revokedConsumableDebt once"
    )
}

// 8. Concurrent purchase of the same product is rejected while in-flight.
do {
    var iap = IAPStateMachine(products: sampleCatalog)
    let first = iap.beginPurchase(productId: "gems_500")
    let duplicate = iap.beginPurchase(productId: "gems_500")
    let differentProduct = iap.beginPurchase(productId: "remove_ads")
    check(
        first == .started(.purchasing(productId: "gems_500"))
            && duplicate == .rejected(.alreadyInFlight)
            && differentProduct == .started(.purchasing(productId: "remove_ads")),
        "concurrent duplicate purchase of same product must be rejected while different product is allowed"
    )
}

// 9. Auto-renewable subscription expires accurately after expiresTimestamp.
do {
    var store = FakeStore(products: sampleCatalog)
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "vip_monthly")
    let ev = store.submitPurchase(productId: "vip_monthly", nowUnix: baseUnix)
    _ = iap.handle(ev, nowUnix: baseUnix)
    let activeBefore = iap.ledger.isSubscriptionActive("vip_monthly", at: baseUnix + 30 * daySec - 1)
    let activeAtBoundary = iap.ledger.isSubscriptionActive("vip_monthly", at: baseUnix + 30 * daySec)
    let activeAfter = iap.ledger.isSubscriptionActive("vip_monthly", at: baseUnix + 31 * daySec)
    check(
        activeBefore && !activeAtBoundary && !activeAfter,
        "subscription must be active before expiryTimestamp and inactive at/after expiryTimestamp"
    )
}

// 10. Invalid receipt signature fails verification with zero grant.
do {
    var store = FakeStore(products: sampleCatalog)
    store.scriptedOutcomes["gems_500"] = .corruptedSignature
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "gems_500")
    let ev = store.submitPurchase(productId: "gems_500", nowUnix: baseUnix)
    let resultState = iap.handle(ev, nowUnix: baseUnix)
    check(
        resultState == .failed(productId: "gems_500", reason: .verificationFailed)
            && iap.ledger.currencyBalance == 0 && iap.finishedTransactions.isEmpty,
        "corrupted receipt signature must fail verification with zero grant"
    )
}

// 11. Transition history records exact legal state path for Ask-to-Buy flow.
do {
    var store = FakeStore(products: sampleCatalog)
    store.scriptedOutcomes["remove_ads"] = .pendingAskToBuy
    var iap = IAPStateMachine(products: sampleCatalog)
    _ = iap.beginPurchase(productId: "remove_ads")
    let pendingEv = store.submitPurchase(productId: "remove_ads", nowUnix: baseUnix)
    _ = iap.handle(pendingEv, nowUnix: baseUnix)
    guard case .purchasePending(_, let txId) = pendingEv else {
        check(false, "expected pending")
        exit(1)
    }
    let approveEv = store.approvePending(transactionId: txId)!
    _ = iap.handle(approveEv, nowUnix: baseUnix + 600)
    let expected: [PurchaseState] = [
        .idle,
        .purchasing(productId: "remove_ads"),
        .pending(productId: "remove_ads", transactionId: txId),
        .verifying(productId: "remove_ads", transactionId: txId),
        .granted(productId: "remove_ads", transactionId: txId),
        .finished(productId: "remove_ads", transactionId: txId)
    ]
    check(
        iap.transitionHistory == expected,
        "transition history must match exact idle->purchasing->pending->verifying->granted->finished path"
    )
}

// 12. Determinism + throughput benchmark.
do {
    func runScenario(seed: UInt64) -> (EntitlementLedger, [String]) {
        var store = FakeStore(products: sampleCatalog, seed: seed)
        var iap = IAPStateMachine(products: sampleCatalog)
        for i in 0..<25 {
            let pid = sampleCatalog[i % sampleCatalog.count].productId
            store.scriptedOutcomes[pid] = (i % 7 == 0) ? .cancel : .succeed
            _ = iap.beginPurchase(productId: pid)
            let ev = store.submitPurchase(productId: pid, nowUnix: baseUnix + Int64(i) * 600)
            _ = iap.handle(ev, nowUnix: baseUnix + Int64(i) * 600)
            if i % 5 == 0 {
                // Replay to exercise idempotency
                _ = iap.handle(ev, nowUnix: baseUnix + Int64(i) * 600 + 5)
            }
        }
        return (iap.ledger, iap.finishedTransactions)
    }

    let runA = runScenario(seed: 0xABCD_1234)
    let runB = runScenario(seed: 0xABCD_1234)
    check(runA == runB, "seeded FakeStore purchase scenario must be 100% deterministic")

    // Micro-benchmark: 20,000 verified consumable purchases
    let benchCount = 20_000
    var benchStore = FakeStore(products: sampleCatalog, seed: 42)
    var benchIAP = IAPStateMachine(products: sampleCatalog)
    let tStart = DispatchTime.now().uptimeNanoseconds
    for i in 0..<benchCount {
        _ = benchIAP.beginPurchase(productId: "gems_500")
        let ev = benchStore.submitPurchase(productId: "gems_500", nowUnix: baseUnix + Int64(i))
        _ = benchIAP.handle(ev, nowUnix: baseUnix + Int64(i))
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - tStart
    let usPerTx = Double(elapsedNs) / Double(benchCount) / 1_000.0
    print(String(
        format: "telemetry: 25-op sim balance=%d processed=%d finished=%d | bench=%.2f us/tx (%d txs)",
        runA.0.currencyBalance, runA.0.processedTransactions.count, runA.1.count, usPerTx, benchCount
    ))
}

print("all checks PASS (\(checkCount))")
