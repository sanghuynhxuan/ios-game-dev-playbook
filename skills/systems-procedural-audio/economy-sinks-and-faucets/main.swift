import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func f(_ x: Double) -> String { String(format: "%.1f", x) }

var A = Params(); A.repairShare = 0.0; A.consumables = 0; A.upgradeBase = 1e9           // faucets only
var B = Params()                                                                        // default sinks
var C = Params(); C.repairShare = 0.9; C.consumables = 60                               // sinks too hungry
var E = Params(); E.dailyEarn = 100; E.maxUpgrades = 8                                                 // more faucets and a finite upgrade sink, no steering
var D = E; D.controller = true; D.targetMean = 3000                                      // same faucets plus feedback upkeep

let ra = simulate(A, seed: 1), rb = simulate(B, seed: 1), rc = simulate(C, seed: 1), re = simulate(E, seed: 1), rd = simulate(D, seed: 1)
print("end mean balance: A \(f(ra.meanBalance.last!)) B \(f(rb.meanBalance.last!)) C \(f(rc.meanBalance.last!)) E \(f(re.meanBalance.last!)) D \(f(rd.meanBalance.last!))")
print("sink/faucet last 30d: A \(f(sinkRatio(ra) * 100))% B \(f(sinkRatio(rb) * 100))% C \(f(sinkRatio(rc) * 100))% E \(f(sinkRatio(re) * 100))% D \(f(sinkRatio(rd) * 100))%")

check(health(ra) == .inflating, "no sinks: inflation detected")
check(health(rb) == .stable, "default sinks: economy reads stable")
check(health(re) == .inflating, "finite upgrade sink without steering: inflation detected")
check(health(rc) == .deflating, "starved economy: deflation detected")
check(rb.meanBalance.last! > 20 && rb.meanBalance.last! < 5000, "default sinks: mean balance is sane (\(f(rb.meanBalance.last!)))")
check(ra.meanBalance.last! > 10 * rb.meanBalance.last!, "no sinks: 10x more gold in circulation than balanced economy")

// the ledger must reconcile: opening + faucets - sinks = closing supply
for (n, r) in [("A", ra), ("B", rb), ("C", rc), ("E", re), ("D", rd)] {
    let diff = abs(r.ledger.opening + r.ledger.faucet - r.ledger.sink - r.endSum)
    check(diff < 1e-6 * max(1, r.ledger.faucet), "ledger reconciles in scenario \(n)")
}

// feedback controller pulls the inflating economy back
check(re.meanBalance.last! > 1.5 * rd.meanBalance.last!, "controller: mean balance \(f(rd.meanBalance.last!)) vs \(f(re.meanBalance.last!)) without it")
check(rd.fee.last! > 0.002 && rd.fee.last! < 0.1, "controller upkeep settled inside its clamp (\(String(format: "%.2f", rd.fee.last! * 100))% of balance per day)")
check(health(rd) != .inflating, "controller: economy no longer reads inflating")
check(simulate(B, seed: 1).meanBalance == rb.meanBalance, "same seed, same economy")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = "day,A,B,C,E,D,feeD\n"
    for i in 0..<A.days { s += "\(i + 1),\(ra.meanBalance[i]),\(rb.meanBalance[i]),\(rc.meanBalance[i]),\(re.meanBalance[i]),\(rd.meanBalance[i]),\(rd.fee[i])\n" }
    try? s.write(toFile: CommandLine.arguments[2] + "/econ.csv", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
