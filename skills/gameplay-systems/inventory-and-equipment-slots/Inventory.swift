import Foundation

public enum ItemCategory: Int, Comparable {
    case weapon = 0
    case armor = 1
    case consumable = 2
    case material = 3

    public static func < (lhs: ItemCategory, rhs: ItemCategory) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum EquipSlot: String, Hashable, CaseIterable {
    case mainHand
    case offHand
    case twoHand
    case chest
    case ring
}

public struct StatBlock: Equatable {
    public var attack: Int
    public var defense: Int
    public var speed: Int
    public var maxHP: Int

    public init(attack: Int = 0, defense: Int = 0, speed: Int = 0, maxHP: Int = 0) {
        self.attack = attack
        self.defense = defense
        self.speed = speed
        self.maxHP = maxHP
    }

    public static let zero = StatBlock()

    public static func + (lhs: StatBlock, rhs: StatBlock) -> StatBlock {
        StatBlock(
            attack: lhs.attack + rhs.attack,
            defense: lhs.defense + rhs.defense,
            speed: lhs.speed + rhs.speed,
            maxHP: lhs.maxHP + rhs.maxHP
        )
    }

    public static func - (lhs: StatBlock, rhs: StatBlock) -> StatBlock {
        StatBlock(
            attack: lhs.attack - rhs.attack,
            defense: lhs.defense - rhs.defense,
            speed: lhs.speed - rhs.speed,
            maxHP: lhs.maxHP - rhs.maxHP
        )
    }
}

public struct ItemDef {
    public let id: String
    public let name: String
    public let category: ItemCategory
    public let maxStack: Int
    public let weight: Double
    public let equipSlot: EquipSlot?
    public let stats: StatBlock

    public init(
        id: String,
        name: String,
        category: ItemCategory,
        maxStack: Int,
        weight: Double,
        equipSlot: EquipSlot? = nil,
        stats: StatBlock = .zero
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.maxStack = max(1, maxStack)
        self.weight = max(0.0, weight)
        self.equipSlot = equipSlot
        self.stats = stats
    }
}

public struct ItemStack: Equatable {
    public let itemID: String
    public var count: Int

    public init(itemID: String, count: Int) {
        self.itemID = itemID
        self.count = count
    }
}

public enum InventoryError: Error, Equatable {
    case unknownItem
    case invalidQuantity
    case insufficientSpace
    case overweight
    case invalidSlotIndex
    case emptySlot
    case notEquippable
    case slotAlreadyEmpty
}

public enum InventoryResult: Equatable {
    case ok
    case failed(InventoryError)
}

public struct EquipmentLoadout: Equatable {
    public var mainHand: String? = nil
    public var offHand: String? = nil
    public var chest: String? = nil
    public var ring: String? = nil

    public var allItemIDs: [String] {
        [mainHand, offHand, chest, ring].compactMap { $0 }
    }
}

public struct InventoryManager {
    public let capacity: Int
    public let maxWeight: Double
    public private(set) var catalog: [String: ItemDef]
    public private(set) var slots: [ItemStack?]
    public private(set) var equipment = EquipmentLoadout()

    public init(capacity: Int, maxWeight: Double, items: [ItemDef]) {
        self.capacity = max(1, capacity)
        self.maxWeight = max(0.0, maxWeight)
        var map: [String: ItemDef] = [:]
        for def in items {
            map[def.id] = def
        }
        self.catalog = map
        self.slots = Array(repeating: nil, count: self.capacity)
    }

    public func bagWeight() -> Double {
        var total = 0.0
        for slot in slots {
            if let s = slot, let def = catalog[s.itemID] {
                total += def.weight * Double(s.count)
            }
        }
        return total
    }

    public func equippedWeight() -> Double {
        equipment.allItemIDs.reduce(0.0) { $0 + (catalog[$1]?.weight ?? 0.0) }
    }

    public func totalCarriedWeight() -> Double {
        bagWeight() + equippedWeight()
    }

    public func freeSlotCount() -> Int {
        slots.reduce(0) { $0 + ($1 == nil ? 1 : 0) }
    }

    public func itemCount(of itemID: String, includeEquipped: Bool = true) -> Int {
        var total = 0
        for slot in slots {
            if let s = slot, s.itemID == itemID {
                total += s.count
            }
        }
        if includeEquipped {
            for eq in equipment.allItemIDs where eq == itemID {
                total += 1
            }
        }
        return total
    }

    public func totalItemCount() -> Int {
        let inBag = slots.reduce(0) { $0 + ($1?.count ?? 0) }
        return inBag + equipment.allItemIDs.count
    }

    public func equippedStats() -> StatBlock {
        equipment.allItemIDs.reduce(.zero) { acc, id in
            acc + (catalog[id]?.stats ?? .zero)
        }
    }

    /// Atomic add: fills partial stacks first, then empty slots.
    /// If weight or slot space is insufficient, mutates nothing and returns an error.
    @discardableResult
    public mutating func addAtomic(itemID: String, count: Int) -> InventoryResult {
        guard let def = catalog[itemID] else { return .failed(.unknownItem) }
        guard count > 0 else { return .failed(.invalidQuantity) }

        let addedWeight = def.weight * Double(count)
        if totalCarriedWeight() + addedWeight > maxWeight + 1e-9 {
            return .failed(.overweight)
        }

        let snapshot = slots
        var remaining = count

        // Pass 1: top up existing partial stacks.
        for i in slots.indices where remaining > 0 {
            if let existing = slots[i], existing.itemID == itemID, existing.count < def.maxStack {
                let take = min(remaining, def.maxStack - existing.count)
                slots[i]?.count += take
                remaining -= take
            }
        }

        // Pass 2: place remainder into empty slots.
        for i in slots.indices where remaining > 0 {
            if slots[i] == nil {
                let take = min(remaining, def.maxStack)
                slots[i] = ItemStack(itemID: itemID, count: take)
                remaining -= take
            }
        }

        if remaining > 0 {
            slots = snapshot
            return .failed(.insufficientSpace)
        }
        return .ok
    }

    /// Best-effort add: inserts as many units as fit in weight and slots, returning (added, remainder).
    public mutating func addPartial(itemID: String, count: Int) -> (added: Int, remainder: Int) {
        guard let def = catalog[itemID], count > 0 else { return (0, max(0, count)) }

        var maxByWeight = count
        if def.weight > 1e-9 {
            let roomWeight = max(0.0, maxWeight - totalCarriedWeight() + 1e-9)
            maxByWeight = min(count, Int(floor(roomWeight / def.weight)))
        }
        if maxByWeight <= 0 {
            return (0, count)
        }

        var remaining = maxByWeight
        for i in slots.indices where remaining > 0 {
            if let existing = slots[i], existing.itemID == itemID, existing.count < def.maxStack {
                let take = min(remaining, def.maxStack - existing.count)
                slots[i]?.count += take
                remaining -= take
            }
        }
        for i in slots.indices where remaining > 0 {
            if slots[i] == nil {
                let take = min(remaining, def.maxStack)
                slots[i] = ItemStack(itemID: itemID, count: take)
                remaining -= take
            }
        }
        let added = maxByWeight - remaining
        return (added, count - added)
    }

    @discardableResult
    public mutating func splitStack(from: Int, to: Int, amount: Int) -> Bool {
        guard slots.indices.contains(from), slots.indices.contains(to), from != to else { return false }
        guard let src = slots[from], slots[to] == nil else { return false }
        guard amount > 0 && amount < src.count else { return false }
        slots[from]?.count -= amount
        slots[to] = ItemStack(itemID: src.itemID, count: amount)
        return true
    }

    @discardableResult
    public mutating func mergeStacks(from: Int, to: Int) -> Int {
        guard slots.indices.contains(from), slots.indices.contains(to), from != to else { return 0 }
        guard let src = slots[from], let dst = slots[to], src.itemID == dst.itemID else { return 0 }
        guard let def = catalog[src.itemID] else { return 0 }
        let room = def.maxStack - dst.count
        guard room > 0 else { return 0 }
        let moved = min(room, src.count)
        slots[to]?.count += moved
        if src.count == moved {
            slots[from] = nil
        } else {
            slots[from]?.count -= moved
        }
        return moved
    }

    private func evictedItems(for equipSlot: EquipSlot) -> [String] {
        switch equipSlot {
        case .mainHand:
            return [equipment.mainHand].compactMap { $0 }
        case .offHand:
            var out: [String] = []
            if let off = equipment.offHand { out.append(off) }
            // Equipping an off-hand item must also unequip a two-handed weapon in mainHand.
            if let main = equipment.mainHand, catalog[main]?.equipSlot == .twoHand {
                out.append(main)
            }
            return out
        case .twoHand:
            var out: [String] = []
            if let main = equipment.mainHand { out.append(main) }
            if let off = equipment.offHand { out.append(off) }
            return out
        case .chest:
            return [equipment.chest].compactMap { $0 }
        case .ring:
            return [equipment.ring].compactMap { $0 }
        }
    }

    /// Pure preview: exact stat delta if `itemID` were equipped right now.
    public func previewEquipDelta(itemID: String) -> StatBlock? {
        guard let def = catalog[itemID], let targetSlot = def.equipSlot else { return nil }
        let removedStats = evictedItems(for: targetSlot).reduce(.zero) { acc, id in
            acc + (catalog[id]?.stats ?? .zero)
        }
        return def.stats - removedStats
    }

    public func previewEquipDelta(fromBagSlot index: Int) -> StatBlock? {
        guard slots.indices.contains(index), let stack = slots[index] else { return nil }
        return previewEquipDelta(itemID: stack.itemID)
    }

    /// Atomic equip: removes 1 unit from `fromBagSlot`, returns all evicted items to bag,
    /// and rolls back completely if bag lacks space (zero item loss or duplication).
    @discardableResult
    public mutating func equip(fromBagSlot index: Int) -> InventoryResult {
        guard slots.indices.contains(index) else { return .failed(.invalidSlotIndex) }
        guard let stack = slots[index] else { return .failed(.emptySlot) }
        guard let def = catalog[stack.itemID], let targetSlot = def.equipSlot else {
            return .failed(.notEquippable)
        }

        let backupSlots = slots
        let backupEquip = equipment

        // 1. Remove 1 unit of the item being equipped from the bag.
        if stack.count == 1 {
            slots[index] = nil
        } else {
            slots[index]?.count -= 1
        }

        // 2. Evict conflicting equipped item(s) and return them to the bag.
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

        // 3. Return evicted items to bag (totalCarriedWeight is unchanged).
        for returnedID in toReturn {
            if case .failed(let err) = addAtomic(itemID: returnedID, count: 1) {
                slots = backupSlots
                equipment = backupEquip
                return .failed(err)
            }
        }
        return .ok
    }

    @discardableResult
    public mutating func unequip(_ slot: EquipSlot) -> InventoryResult {
        let backupSlots = slots
        let backupEquip = equipment

        let removedID: String?
        switch slot {
        case .mainHand, .twoHand:
            removedID = equipment.mainHand
            equipment.mainHand = nil
        case .offHand:
            removedID = equipment.offHand
            equipment.offHand = nil
        case .chest:
            removedID = equipment.chest
            equipment.chest = nil
        case .ring:
            removedID = equipment.ring
            equipment.ring = nil
        }

        guard let id = removedID else {
            return .failed(.slotAlreadyEmpty)
        }

        if case .failed(let err) = addAtomic(itemID: id, count: 1) {
            slots = backupSlots
            equipment = backupEquip
            return .failed(err)
        }
        return .ok
    }

    /// Deterministic sort: compacts partial stacks, then sorts by (category, itemID, count desc).
    public mutating func sortBag() {
        var countsByID: [String: Int] = [:]
        for slot in slots {
            if let s = slot {
                countsByID[s.itemID, default: 0] += s.count
            }
        }

        let orderedIDs = countsByID.keys.sorted { a, b in
            let ca = catalog[a]?.category ?? .material
            let cb = catalog[b]?.category ?? .material
            if ca != cb { return ca < cb }
            return a < b
        }

        var rebuilt: [ItemStack?] = []
        rebuilt.reserveCapacity(capacity)
        for id in orderedIDs {
            guard let def = catalog[id] else { continue }
            var rem = countsByID[id] ?? 0
            while rem > 0 {
                let take = min(rem, def.maxStack)
                rebuilt.append(ItemStack(itemID: id, count: take))
                rem -= take
            }
        }
        while rebuilt.count < capacity {
            rebuilt.append(nil)
        }
        slots = rebuilt
    }

    public func stateHash() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        func mix(_ v: UInt64) {
            h ^= v
            h = h &* 1099511628211
        }
        func mixStr(_ s: String?) {
            if let s = s {
                for b in s.utf8 { mix(UInt64(b)) }
            }
            mix(0xFF)
        }
        for s in slots {
            mixStr(s?.itemID)
            mix(UInt64(s?.count ?? 0))
        }
        mixStr(equipment.mainHand)
        mixStr(equipment.offHand)
        mixStr(equipment.chest)
        mixStr(equipment.ring)
        return h
    }
}
