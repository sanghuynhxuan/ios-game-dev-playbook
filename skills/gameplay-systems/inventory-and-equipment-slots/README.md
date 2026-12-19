# inventory-and-equipment-slots

## What it is

A stackable grid inventory and character equipment manager in pure Swift. It handles partial-stack topping before opening new slots, atomic and best-effort additions under slot and weight caps, stack splitting and merging, conflict-safe equipment swapping (including two-handed weapons that occupy both hands), pure stat-diff previews, and deterministic bag sorting.

## When to use / when not

Use it as the data model for RPGs, survival games, extraction shooters, and action adventures with fixed bag slots, carry weight, and gear loadouts. Keeping all legality and rollback logic inside a pure value-type struct lets you drive UI tooltips, drag-and-drop previews, save serialization, and automated invariant fuzz tests from one source of truth.

Do not use it for Tetris-style 2D spatial grids with multi-cell item shapes (pair it with a 2D occupancy grid instead) or unlimited list-based inventories where slots and stack caps do not exist.

## How it works

`InventoryManager` stores a fixed-length `slots: [ItemStack?]` array and an `EquipmentLoadout` struct (`mainHand`, `offHand`, `chest`, `ring`).

1. **Two-pass insertion (`addAtomic` / `addPartial`)**: pass 1 tops up existing partial stacks of `itemID` up to `def.maxStack`; pass 2 fills `nil` slots. `addAtomic` snapshots `slots` before writing and restores the snapshot if remaining count > 0 or if carried weight exceeds `maxWeight`.
2. **Carried weight includes equipped gear**: `totalCarriedWeight() = bagWeight() + equippedWeight()`. Because moving an item between bag and hand never changes carried weight, equipping or unequipping can never fail unexpectedly on a weight check.
3. **Two-hand conflict rule with atomic rollback**:
   - Equipping a `.twoHand` weapon removes 1 unit from the bag slot, evicts both `mainHand` and `offHand`, and tries to insert both returned items via `addAtomic`. If the bag had 0 free slots (freeing 1 slot when taking the two-hander out is still 1 slot short for returning 2 items), the snapshot rollback restores the exact pre-equip bag and loadout with zero item loss or duplication.
   - Equipping an `.offHand` item while holding a `.twoHand` weapon automatically evicts the two-handed weapon back to the bag.
4. **Pure stat preview (`previewEquipDelta`)**: computes `newItem.stats - sum(evictedItems.stats)` without mutating inventory state, so UI comparison tooltips show exact net changes even for two-handed swaps.
5. **Deterministic `sortBag()`**: aggregates total quantities per `itemID`, sorts keys by `(category, itemID)`, and repacks full stacks followed by trailing `nil` slots.

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Starting bag capacity / carry weight | `30 slots` / `500.0 kg` | GUESS | Typical action-RPG backpack starting budget |
| Stack limits (`potion` / `iron_ore` / gear) | `10` / `20` / `1` | GUESS | Gear non-stackable so equips always clear 1 slot |
| Claymore swap over Sword + Kite Shield | `(+16 ATK, -12 DEF, -3 SPD, -15 MaxHP)` | MEASURED | `previewEquipDelta` equals actual post-equip delta |
| Partial add under `30 kg` cap (`25 kg` + 5x `2 kg` ore) | `added = 2, remainder = 3` (`29.0 kg`) | MEASURED | Rejects over-weight units cleanly |
| Full-bag 2H equip rollback (0 free slots) | `.failed(.insufficientSpace)`, hash unchanged | MEASURED | Zero items lost or duplicated |
| 2000 full 30-slot add + equip + sort cycles (Apple Silicon laptop class) | `9.05 us/cycle` (`18.11 ms` total) | MEASURED | Value-type snapshots stay fast under `-O` |

## Code walk-through

```swift
@discardableResult
public mutating func equip(fromBagSlot index: Int) -> InventoryResult {
    guard slots.indices.contains(index) else { return .failed(.invalidSlotIndex) }
    guard let stack = slots[index] else { return .failed(.emptySlot) }
    guard let def = catalog[stack.itemID], let targetSlot = def.equipSlot else {
        return .failed(.notEquippable)
    }

    let backupSlots = slots
    let backupEquip = equipment

    if stack.count == 1 {
        slots[index] = nil
    } else {
        slots[index]?.count -= 1
    }

    let toReturn = evictedItems(for: targetSlot)
    switch targetSlot {
    case .mainHand:
        equipment.mainHand = def.id
    case .offHand:
        if let main = equipment.mainHand, catalog[main]?.equipSlot == .twoHand {
            equipment.mainHand = nil
        }
        equipment.offHand = def.id
    case .twoHand:
        equipment.mainHand = def.id
        equipment.offHand = nil
    case .chest:
        equipment.chest = def.id
    case .ring:
        equipment.ring = def.id
    }

    for returnedID in toReturn {
        if case .failed(let err) = addAtomic(itemID: returnedID, count: 1) {
            slots = backupSlots
            equipment = backupEquip
            return .failed(err)
        }
    }
    return .ok
}
```

Removing the bag item before returning evicted gear handles the 1-for-1 full-bag swap naturally (freeing the source slot so the displaced item fits), while the snapshot rollback protects the 1-for-2 two-hand swap from losing the off-hand item when the bag is full.

## Pitfalls

1. **Deleting the displaced off-hand item during a two-hand equip.** If you overwrite `mainHand` and `offHand` before checking whether both returned items fit in the bag, players silently lose their shield when their bag is full. Always wrap multi-slot swaps in an atomic transaction.
2. **Excluding equipped weight from carry weight.** If only bag items count toward `maxWeight`, unequipping heavy armor can fail with `.overweight` and trap the player in their gear. Count carried weight across both bag and equipment.
3. **Previewing equip stats against only the primary slot.** Comparing a `.twoHand` sword against `mainHand` alone hides the lost `offHand` shield defense and misleads the player. Always diff against the full `evictedItems` list.
4. **Creating new stacks before topping up partial ones.** Players end up with five half-empty potion stacks and hit "bag full" early. Always run the partial-stack top-up pass before allocating empty slots.
5. **Forgetting conservation invariants in tests.** Item duplication bugs hide in split, merge, sort, and failed-equip branches. Assert `totalItemCount()` before and after every operation.

## How we test it

Compile and run with:

```sh
swiftc -O -swift-version 5 Inventory.swift main.swift -o /tmp/t_inv && /tmp/t_inv && rm -f /tmp/t_inv
```

The 12 checks in `main.swift` verify: partial-stack top-up before new slot allocation, overflow spilling across slots, atomic rollback vs exact partial-add remainder, carry weight enforcement, multi-slot stat summation, two-handed equip returning both `mainHand` and `offHand`, full-bag two-hand equip failing atomically with zero item loss, off-hand equip evicting a two-hand weapon, exact equality between `previewEquipDelta` and actual post-equip delta, split/merge count conservation, deterministic compaction sort, and sequence hash determinism.

## Try this

1. Add a second ring slot (`ring1` and `ring2`) where equipping a ring fills an empty ring slot first and replaces `ring1` only when both are occupied, and update `previewEquipDelta` to match.
2. Add a `swapBagSlots(a: Int, b: Int)` method that merges when `a` and `b` hold the same stackable item and swaps otherwise, then verify `totalItemCount()` conservation across 1000 seeded random operations.
3. Add item durability or per-instance enchantment rolls by changing `ItemStack` to carry an optional `instanceData` struct and disabling stacking whenever `instanceData != nil`.
