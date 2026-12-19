import Foundation

var passed = 0
var failed = 0

func check(_ cond: Bool, _ msg: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(msg)")
    }
}

func makeCatalog() -> [ItemDef] {
    [
        ItemDef(id: "potion", name: "Health Potion", category: .consumable, maxStack: 10, weight: 0.5),
        ItemDef(id: "iron_ore", name: "Iron Ore", category: .material, maxStack: 20, weight: 2.0),
        ItemDef(id: "sword", name: "Steel Sword", category: .weapon, maxStack: 1, weight: 3.0, equipSlot: .mainHand, stats: StatBlock(attack: 18, defense: 0, speed: 2, maxHP: 0)),
        ItemDef(id: "shield", name: "Kite Shield", category: .armor, maxStack: 1, weight: 4.5, equipSlot: .offHand, stats: StatBlock(attack: 0, defense: 14, speed: -1, maxHP: 15)),
        ItemDef(id: "greatsword", name: "Claymore", category: .weapon, maxStack: 1, weight: 7.0, equipSlot: .twoHand, stats: StatBlock(attack: 34, defense: 2, speed: -2, maxHP: 0)),
        ItemDef(id: "plate", name: "Iron Plate", category: .armor, maxStack: 1, weight: 9.0, equipSlot: .chest, stats: StatBlock(attack: 0, defense: 25, speed: -2, maxHP: 40)),
        ItemDef(id: "ring_haste", name: "Ring of Haste", category: .armor, maxStack: 1, weight: 0.2, equipSlot: .ring, stats: StatBlock(attack: 3, defense: 0, speed: 6, maxHP: 0)),
        ItemDef(id: "boulder", name: "Heavy Boulder", category: .material, maxStack: 5, weight: 25.0)
    ]
}

// 1. Stackable add fills existing partial stack before consuming a new slot
do {
    var inv = InventoryManager(capacity: 4, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "potion", count: 6)
    _ = inv.addAtomic(itemID: "potion", count: 4)
    check(
        inv.slots[0] == ItemStack(itemID: "potion", count: 10) && inv.slots[1] == nil && inv.freeSlotCount() == 3,
        "adding 4 potions tops up existing stack of 6 to 10 without taking a second slot"
    )
}

// 2. Exceeding maxStack spills cleanly into next empty slot
do {
    var inv = InventoryManager(capacity: 4, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "potion", count: 7)
    _ = inv.addAtomic(itemID: "potion", count: 8)
    check(
        inv.slots[0] == ItemStack(itemID: "potion", count: 10) && inv.slots[1] == ItemStack(itemID: "potion", count: 5),
        "exceeding maxStack=10 spills remainder cleanly into next slot (10 + 5)"
    )
}

// 3. Atomic add past slot capacity fails cleanly without partial mutation; partial add returns exact remainder
do {
    var inv = InventoryManager(capacity: 2, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "potion", count: 15) // slots: [10, 5]
    let hashBefore = inv.stateHash()
    let atomicRes = inv.addAtomic(itemID: "potion", count: 8) // only 5 fit
    let unchanged = (inv.stateHash() == hashBefore)
    let partial = inv.addPartial(itemID: "potion", count: 8)
    check(
        atomicRes == .failed(.insufficientSpace) && unchanged && partial.added == 5 && partial.remainder == 3 && inv.itemCount(of: "potion") == 20,
        "atomic add rolls back cleanly on overflow; partial add returns exact (added=5, remainder=3)"
    )
}

// 4. Weight limit is strictly enforced
do {
    var inv = InventoryManager(capacity: 6, maxWeight: 30.0, items: makeCatalog())
    let ok1 = inv.addAtomic(itemID: "boulder", count: 1) // 25 kg
    let fail2 = inv.addAtomic(itemID: "boulder", count: 1) // would be 50 kg > 30
    let partial = inv.addPartial(itemID: "iron_ore", count: 5) // 2 kg each -> 2 fit (4 kg -> 29 kg), 3 remainder
    check(
        ok1 == .ok && fail2 == .failed(.overweight) && partial.added == 2 && partial.remainder == 3,
        "weight cap 30 kg blocks second 25 kg boulder and accepts exact 2x 2 kg ore"
    )
}

// 5. Equipping mainHand + offHand + chest + ring sums stats cleanly
do {
    var inv = InventoryManager(capacity: 6, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "sword", count: 1)
    _ = inv.addAtomic(itemID: "shield", count: 1)
    _ = inv.addAtomic(itemID: "plate", count: 1)
    _ = inv.addAtomic(itemID: "ring_haste", count: 1)
    for idx in 0..<4 {
        _ = inv.equip(fromBagSlot: idx)
    }
    let expected = StatBlock(attack: 21, defense: 39, speed: 5, maxHP: 55)
    check(
        inv.equippedStats() == expected && inv.freeSlotCount() == 6 && inv.totalItemCount() == 4,
        "equipping 4 slots sums stats identically and conserves total item count"
    )
}

// 6. Equipping twoHand unequips BOTH mainHand and offHand into bag cleanly
do {
    var inv = InventoryManager(capacity: 4, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "sword", count: 1)
    _ = inv.addAtomic(itemID: "shield", count: 1)
    _ = inv.addAtomic(itemID: "greatsword", count: 1)
    _ = inv.equip(fromBagSlot: 0) // sword
    _ = inv.equip(fromBagSlot: 1) // shield
    let res = inv.equip(fromBagSlot: 2) // greatsword
    check(
        res == .ok &&
        inv.equipment.mainHand == "greatsword" &&
        inv.equipment.offHand == nil &&
        inv.itemCount(of: "sword", includeEquipped: false) == 1 &&
        inv.itemCount(of: "shield", includeEquipped: false) == 1 &&
        inv.totalItemCount() == 3,
        "equipping twoHand returns both mainHand and offHand to bag with zero item loss"
    )
}

// 7. Equipping twoHand when bag has 0 free slots fails atomically with ZERO item loss or duplication
do {
    var inv = InventoryManager(capacity: 2, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "sword", count: 1)
    _ = inv.addAtomic(itemID: "shield", count: 1)
    _ = inv.equip(fromBagSlot: 0)
    _ = inv.equip(fromBagSlot: 1)
    // Fill both bag slots: slot 0 = greatsword, slot 1 = potion
    _ = inv.addAtomic(itemID: "greatsword", count: 1)
    _ = inv.addAtomic(itemID: "potion", count: 5)
    // Removing greatsword frees only 1 slot, but sword + shield need 2 slots -> MUST fail atomically!
    let hashBefore = inv.stateHash()
    let countBefore = inv.totalItemCount()
    let res = inv.equip(fromBagSlot: 0)
    check(
        res == .failed(.insufficientSpace) &&
        inv.stateHash() == hashBefore &&
        inv.totalItemCount() == countBefore &&
        inv.equipment.mainHand == "sword" &&
        inv.equipment.offHand == "shield",
        "twoHand equip with 0 extra bag slots rolls back atomically with zero item loss"
    )
}

// 8. Equipping offHand while holding twoHand cleanly unequips twoHand back into bag
do {
    var inv = InventoryManager(capacity: 3, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "greatsword", count: 1)
    _ = inv.addAtomic(itemID: "shield", count: 1)
    _ = inv.equip(fromBagSlot: 0)
    let res = inv.equip(fromBagSlot: 1)
    check(
        res == .ok &&
        inv.equipment.mainHand == nil &&
        inv.equipment.offHand == "shield" &&
        inv.itemCount(of: "greatsword", includeEquipped: false) == 1 &&
        inv.totalItemCount() == 2,
        "equipping offHand evicts twoHand weapon back into bag cleanly"
    )
}

// 9. previewEquipDelta matches actual post-equip stat change identically (including twoHand swap)
do {
    var inv = InventoryManager(capacity: 4, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "sword", count: 1)
    _ = inv.addAtomic(itemID: "shield", count: 1)
    _ = inv.addAtomic(itemID: "greatsword", count: 1)
    _ = inv.equip(fromBagSlot: 0)
    _ = inv.equip(fromBagSlot: 1)

    let before = inv.equippedStats()
    let preview = inv.previewEquipDelta(fromBagSlot: 2)
    _ = inv.equip(fromBagSlot: 2)
    let actualDelta = inv.equippedStats() - before
    // greatsword (34, 2, -2, 0) - (sword (18, 0, 2, 0) + shield (0, 14, -1, 15)) = (16, -12, -3, -15)
    check(
        preview == actualDelta && actualDelta == StatBlock(attack: 16, defense: -12, speed: -3, maxHP: -15),
        "previewEquipDelta matches actual post-equip stat delta identically (\(String(describing: preview)))"
    )
}

// 10. Split and merge conserve total item count invariant
do {
    var inv = InventoryManager(capacity: 4, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "potion", count: 10)
    let totalBefore = inv.totalItemCount()
    let splitOK = inv.splitStack(from: 0, to: 2, amount: 4) // [6, nil, 4, nil]
    let moved = inv.mergeStacks(from: 2, to: 0)            // moves 4 back -> [10, nil, nil, nil]
    check(
        splitOK && moved == 4 && inv.totalItemCount() == totalBefore && inv.slots[0]?.count == 10 && inv.slots[2] == nil,
        "split and merge conserve total item count and clean up emptied source stack"
    )
}

// 11. Deterministic sort compacts fragmented stacks and orders by category then itemID
do {
    var inv = InventoryManager(capacity: 6, maxWeight: 100.0, items: makeCatalog())
    _ = inv.addAtomic(itemID: "iron_ore", count: 5)
    _ = inv.addAtomic(itemID: "potion", count: 7)
    _ = inv.splitStack(from: 1, to: 3, amount: 3) // fragment potions across slots 1 and 3
    _ = inv.addAtomic(itemID: "sword", count: 1)
    let countBefore = inv.totalItemCount()
    inv.sortBag()
    check(
        inv.slots[0]?.itemID == "sword" &&
        inv.slots[1] == ItemStack(itemID: "potion", count: 7) &&
        inv.slots[2] == ItemStack(itemID: "iron_ore", count: 5) &&
        inv.slots[3] == nil &&
        inv.totalItemCount() == countBefore,
        "sortBag compacts fragmented stacks and orders weapon -> consumable -> material deterministically"
    )
}

// 12. Determinism across identical transaction sequences
do {
    func runSequence() -> UInt64 {
        var inv = InventoryManager(capacity: 8, maxWeight: 120.0, items: makeCatalog())
        _ = inv.addAtomic(itemID: "potion", count: 14)
        _ = inv.addAtomic(itemID: "sword", count: 1)
        _ = inv.addAtomic(itemID: "shield", count: 1)
        _ = inv.addAtomic(itemID: "greatsword", count: 1)
        _ = inv.addAtomic(itemID: "plate", count: 1)
        _ = inv.equip(fromBagSlot: 2)
        _ = inv.equip(fromBagSlot: 3)
        _ = inv.equip(fromBagSlot: 4)
        _ = inv.splitStack(from: 0, to: 7, amount: 3)
        inv.sortBag()
        return inv.stateHash()
    }
    let h1 = runSequence()
    let h2 = runSequence()
    check(h1 == h2, "identical inventory sequences yield bit-identical state hashes (\(String(h1, radix: 16)))")
}

// Benchmark for README
do {
    let start = DispatchTime.now().uptimeNanoseconds
    var sink = 0
    for _ in 0..<2000 {
        var inv = InventoryManager(capacity: 30, maxWeight: 500.0, items: makeCatalog())
        _ = inv.addAtomic(itemID: "potion", count: 25)
        _ = inv.addAtomic(itemID: "iron_ore", count: 35)
        _ = inv.addAtomic(itemID: "sword", count: 1)
        _ = inv.addAtomic(itemID: "shield", count: 1)
        _ = inv.addAtomic(itemID: "greatsword", count: 1)
        _ = inv.equip(fromBagSlot: 5)
        _ = inv.equip(fromBagSlot: 6)
        _ = inv.equip(fromBagSlot: 7)
        inv.sortBag()
        sink &+= inv.equippedStats().attack
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    print(String(format: "bench: 2000 full 30-slot inventory + equip + sort cycles = %.1f us (%.2f us/cycle, sink=%d)", elapsedUs, elapsedUs / 2000.0, sink))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
