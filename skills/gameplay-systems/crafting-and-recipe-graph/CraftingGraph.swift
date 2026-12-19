import Foundation

public struct Ingredient: Equatable {
    public let itemID: String
    public let quantity: Int

    public init(itemID: String, quantity: Int) {
        self.itemID = itemID
        self.quantity = max(1, quantity)
    }
}

public struct Recipe: Equatable {
    public let id: String
    public let outputItemID: String
    public let outputQuantity: Int
    public let ingredients: [Ingredient]
    public let requiredStation: String?
    public let prerequisiteRecipes: [String]

    public init(
        id: String,
        outputItemID: String,
        outputQuantity: Int = 1,
        ingredients: [Ingredient],
        requiredStation: String? = nil,
        prerequisiteRecipes: [String] = []
    ) {
        self.id = id
        self.outputItemID = outputItemID
        self.outputQuantity = max(1, outputQuantity)
        self.ingredients = ingredients
        self.requiredStation = requiredStation
        self.prerequisiteRecipes = prerequisiteRecipes
    }

    /// Aggregates duplicate ingredient entries cleanly into itemID -> total required per single craft.
    public func aggregatedIngredients() -> [String: Int] {
        var map: [String: Int] = [:]
        for ing in ingredients {
            map[ing.itemID, default: 0] += ing.quantity
        }
        return map
    }
}

public enum CraftingError: Equatable {
    case unknownRecipe
    case invalidCount
    case recipeLocked
    case missingStation(String)
    case insufficientIngredients([String: Int])
}

public enum CraftResult: Equatable {
    case ok(outputItemID: String, produced: Int)
    case failed(CraftingError)
}

public enum BreakdownError: Error, Equatable {
    case unknownRecipe
    case cycleDetected([String])
}

public struct MissingPrerequisite: Equatable {
    public let recipeID: String
    public let missingPrereqID: String
}

public struct GraphAnalysisReport {
    public let missingPrerequisites: [MissingPrerequisite]
    public let prereqCycles: [[String]]
    public let craftCycles: [[String]]
    public let topologicalOrder: [String]
    public let tiers: [[String]]

    public var isValid: Bool {
        missingPrerequisites.isEmpty && prereqCycles.isEmpty && craftCycles.isEmpty
    }
}

public struct RecipeGraphAnalyzer {
    /// Static validator for a recipe catalog:
    /// 1. Flags unknown prerequisite recipe IDs.
    /// 2. Detects circular unlock dependencies (`prerequisiteRecipes`) and computes topological tiers.
    /// 3. Detects circular crafting loops (`item A -> recipe B -> item B -> recipe A`).
    public static func analyze(recipes: [Recipe]) -> GraphAnalysisReport {
        var byID: [String: Recipe] = [:]
        var producerByItem: [String: [Recipe]] = [:]
        for r in recipes {
            byID[r.id] = r
            producerByItem[r.outputItemID, default: []].append(r)
        }
        let sortedIDs = byID.keys.sorted()

        // 1. Check missing prerequisites.
        var missing: [MissingPrerequisite] = []
        for id in sortedIDs {
            guard let r = byID[id] else { continue }
            for prereq in r.prerequisiteRecipes.sorted() where byID[prereq] == nil {
                missing.append(MissingPrerequisite(recipeID: id, missingPrereqID: prereq))
            }
        }

        // 2. Topological sort & tier assignment on valid prerequisite edges (Kahn's algorithm, deterministic).
        var indegree: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for id in sortedIDs {
            indegree[id] = 0
            dependents[id] = []
        }
        for id in sortedIDs {
            guard let r = byID[id] else { continue }
            for prereq in Set(r.prerequisiteRecipes) where byID[prereq] != nil {
                indegree[id, default: 0] += 1
                dependents[prereq, default: []].append(id)
            }
        }
        for id in sortedIDs {
            dependents[id]?.sort()
        }

        var ready = sortedIDs.filter { indegree[$0] == 0 }
        var topoOrder: [String] = []
        var tiers: [[String]] = []
        while !ready.isEmpty {
            let currentTier = ready.sorted()
            tiers.append(currentTier)
            var nextReady: [String] = []
            for id in currentTier {
                topoOrder.append(id)
                for dep in dependents[id] ?? [] {
                    indegree[dep, default: 0] -= 1
                    if indegree[dep] == 0 {
                        nextReady.append(dep)
                    }
                }
            }
            ready = nextReady
        }

        // Detect prerequisite cycles if Kahn's algorithm did not visit all nodes.
        var prereqCycles: [[String]] = []
        if topoOrder.count < sortedIDs.count {
            let remaining = Set(sortedIDs).subtracting(topoOrder)
            prereqCycles = findCycles(
                nodes: remaining.sorted(),
                neighbors: { id in
                    (byID[id]?.prerequisiteRecipes ?? []).filter { remaining.contains($0) }.sorted()
                }
            )
        }

        // 3. Detect circular crafting dependency loops across item -> producing recipe -> ingredient item.
        let allItems = Set(recipes.map { $0.outputItemID } + recipes.flatMap { $0.ingredients.map { $0.itemID } }).sorted()
        let craftCycles = findCycles(
            nodes: allItems,
            neighbors: { itemID in
                let producers = producerByItem[itemID] ?? []
                let nextItems = producers.flatMap { $0.ingredients.map { $0.itemID } }
                return Array(Set(nextItems)).sorted()
            }
        )

        return GraphAnalysisReport(
            missingPrerequisites: missing,
            prereqCycles: prereqCycles,
            craftCycles: craftCycles,
            topologicalOrder: topoOrder,
            tiers: tiers
        )
    }

    private static func findCycles(
        nodes: [String],
        neighbors: (String) -> [String]
    ) -> [[String]] {
        // 0 = unvisited, 1 = visiting, 2 = done
        var color: [String: Int] = [:]
        var stack: [String] = []
        var found: [[String]] = []
        var seenSignatures: Set<String> = []

        func dfs(_ u: String) {
            color[u] = 1
            stack.append(u)
            for v in neighbors(u) {
                let state = color[v] ?? 0
                if state == 1 {
                    if let idx = stack.firstIndex(of: v) {
                        let cycle = Array(stack[idx...]) + [v]
                        let sig = cycle.joined(separator: "->")
                        if !seenSignatures.contains(sig) {
                            seenSignatures.insert(sig)
                            found.append(cycle)
                        }
                    }
                } else if state == 0 {
                    dfs(v)
                }
            }
            stack.removeLast()
            color[u] = 2
        }

        for n in nodes where (color[n] ?? 0) == 0 {
            dfs(n)
        }
        return found
    }
}

public struct CraftingEngine {
    public private(set) var recipes: [String: Recipe] = [:]
    public private(set) var producerByItem: [String: Recipe] = [:]
    public var unlockedRecipes: Set<String> = []
    public var inventory: [String: Int] = [:]
    public var availableStations: Set<String> = []

    public init(
        recipes: [Recipe],
        unlockedRecipes: Set<String> = [],
        inventory: [String: Int] = [:],
        availableStations: Set<String> = []
    ) {
        for r in recipes {
            self.recipes[r.id] = r
            if self.producerByItem[r.outputItemID] == nil {
                self.producerByItem[r.outputItemID] = r
            }
        }
        self.unlockedRecipes = unlockedRecipes
        self.inventory = inventory
        self.availableStations = availableStations
    }

    @discardableResult
    public mutating func unlock(recipeID: String) -> Bool {
        guard let r = recipes[recipeID] else { return false }
        for prereq in r.prerequisiteRecipes where !unlockedRecipes.contains(prereq) {
            return false
        }
        unlockedRecipes.insert(recipeID)
        return true
    }

    public func maxCraftable(recipeID: String) -> Int {
        guard let r = recipes[recipeID] else { return 0 }
        guard unlockedRecipes.contains(recipeID) else { return 0 }
        if let station = r.requiredStation, !availableStations.contains(station) {
            return 0
        }
        let reqs = r.aggregatedIngredients()
        if reqs.isEmpty { return 0 }
        var bottleneck = Int.max
        for (itemID, qty) in reqs {
            let have = inventory[itemID, default: 0]
            bottleneck = min(bottleneck, have / qty)
        }
        return max(0, bottleneck)
    }

    @discardableResult
    public mutating func craft(recipeID: String, count: Int = 1) -> CraftResult {
        guard count > 0 else { return .failed(.invalidCount) }
        guard let r = recipes[recipeID] else { return .failed(.unknownRecipe) }
        guard unlockedRecipes.contains(recipeID) else { return .failed(.recipeLocked) }
        if let station = r.requiredStation, !availableStations.contains(station) {
            return .failed(.missingStation(station))
        }

        let reqs = r.aggregatedIngredients()
        var shortages: [String: Int] = [:]
        for (itemID, perCraft) in reqs {
            let needed = perCraft * count
            let have = inventory[itemID, default: 0]
            if have < needed {
                shortages[itemID] = needed - have
            }
        }
        if !shortages.isEmpty {
            return .failed(.insufficientIngredients(shortages))
        }

        // Atomic commit: deduct inputs and add outputs.
        for (itemID, perCraft) in reqs {
            let next = inventory[itemID, default: 0] - perCraft * count
            if next == 0 {
                inventory.removeValue(forKey: itemID)
            } else {
                inventory[itemID] = next
            }
        }
        let produced = r.outputQuantity * count
        inventory[r.outputItemID, default: 0] += produced
        return .ok(outputItemID: r.outputItemID, produced: produced)
    }

    /// Recursively expands a composite recipe down to raw base materials (items with no producing recipe).
    /// Accounts for exact integer batch rounding: crafting `needed` of an item that outputs `Q` per craft
    /// executes `ceil(needed / Q)` crafts.
    public func rawMaterialBreakdown(recipeID: String, count: Int = 1) -> Result<[String: Int], BreakdownError> {
        guard let root = recipes[recipeID] else { return .failure(.unknownRecipe) }
        guard count > 0 else { return .success([:]) }

        var rawTotals: [String: Int] = [:]
        var visiting: [String] = []

        func expandRecipe(_ recipe: Recipe, crafts: Int) -> BreakdownError? {
            if let idx = visiting.firstIndex(of: recipe.id) {
                return .cycleDetected(Array(visiting[idx...]) + [recipe.id])
            }
            visiting.append(recipe.id)
            defer { visiting.removeLast() }

            for (itemID, perCraft) in recipe.aggregatedIngredients().sorted(by: { $0.key < $1.key }) {
                let needed = perCraft * crafts
                if let sub = producerByItem[itemID] {
                    let subCrafts = (needed + sub.outputQuantity - 1) / sub.outputQuantity
                    if let err = expandRecipe(sub, crafts: subCrafts) {
                        return err
                    }
                } else {
                    rawTotals[itemID, default: 0] += needed
                }
            }
            return nil
        }

        if let err = expandRecipe(root, crafts: count) {
            return .failure(err)
        }
        return .success(rawTotals)
    }

    public func stateHash() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        func mix(_ v: UInt64) {
            h ^= v
            h = h &* 1099511628211
        }
        for key in inventory.keys.sorted() {
            for b in key.utf8 { mix(UInt64(b)) }
            mix(0xFE)
            mix(UInt64(bitPattern: Int64(inventory[key] ?? 0)))
        }
        for id in unlockedRecipes.sorted() {
            for b in id.utf8 { mix(UInt64(b)) }
            mix(0xFD)
        }
        return h
    }
}
