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

func makeTechTree() -> [Recipe] {
    [
        Recipe(
            id: "r_plank",
            outputItemID: "plank",
            outputQuantity: 2,
            ingredients: [Ingredient(itemID: "wood_log", quantity: 1)],
            requiredStation: nil,
            prerequisiteRecipes: []
        ),
        Recipe(
            id: "r_iron_ingot",
            outputItemID: "iron_ingot",
            outputQuantity: 1,
            ingredients: [
                Ingredient(itemID: "iron_ore", quantity: 2),
                Ingredient(itemID: "coal", quantity: 1)
            ],
            requiredStation: "smelter",
            prerequisiteRecipes: []
        ),
        Recipe(
            id: "r_handle",
            outputItemID: "handle",
            outputQuantity: 1,
            ingredients: [
                Ingredient(itemID: "plank", quantity: 2),
                Ingredient(itemID: "leather", quantity: 1)
            ],
            requiredStation: "workbench",
            prerequisiteRecipes: ["r_plank"]
        ),
        Recipe(
            id: "r_steel_ingot",
            outputItemID: "steel_ingot",
            outputQuantity: 1,
            ingredients: [
                Ingredient(itemID: "iron_ingot", quantity: 2),
                Ingredient(itemID: "coal", quantity: 2)
            ],
            requiredStation: "forge",
            prerequisiteRecipes: ["r_iron_ingot"]
        ),
        Recipe(
            id: "r_steel_sword",
            outputItemID: "steel_sword",
            outputQuantity: 1,
            ingredients: [
                Ingredient(itemID: "steel_ingot", quantity: 3),
                Ingredient(itemID: "handle", quantity: 1)
            ],
            requiredStation: "forge",
            prerequisiteRecipes: ["r_steel_ingot", "r_handle"]
        ),
        Recipe(
            id: "r_arrow_bundle",
            outputItemID: "arrow",
            outputQuantity: 10,
            ingredients: [
                Ingredient(itemID: "plank", quantity: 1),
                Ingredient(itemID: "iron_ingot", quantity: 1),
                Ingredient(itemID: "feather", quantity: 5)
            ],
            requiredStation: "workbench",
            prerequisiteRecipes: ["r_plank", "r_iron_ingot"]
        )
    ]
}

// 1. Craft succeeds when ingredients, unlock, and station are present; station is not consumed
do {
    var eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: ["r_iron_ingot"],
        inventory: ["iron_ore": 6, "coal": 3],
        availableStations: ["smelter"]
    )
    let res = eng.craft(recipeID: "r_iron_ingot", count: 1)
    check(
        res == .ok(outputItemID: "iron_ingot", produced: 1) &&
        eng.inventory["iron_ore"] == 4 &&
        eng.inventory["coal"] == 2 &&
        eng.inventory["iron_ingot"] == 1 &&
        eng.availableStations.contains("smelter"),
        "craft consumes exact inputs, adds output, and preserves non-consumed workstation"
    )
}

// 2. Missing workstation blocks craft with zero consumption
do {
    var eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: ["r_iron_ingot"],
        inventory: ["iron_ore": 6, "coal": 3],
        availableStations: []
    )
    let before = eng.stateHash()
    let res = eng.craft(recipeID: "r_iron_ingot", count: 1)
    check(
        res == .failed(.missingStation("smelter")) && eng.stateHash() == before,
        "missing workstation rejects craft with zero inventory mutation"
    )
}

// 3. Insufficient ingredient fails atomically leaving inventory untouched
do {
    var eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: ["r_arrow_bundle"],
        inventory: ["plank": 5, "iron_ingot": 5, "feather": 3], // needs 5 feathers
        availableStations: ["workbench"]
    )
    let before = eng.stateHash()
    let res = eng.craft(recipeID: "r_arrow_bundle", count: 1)
    check(
        res == .failed(.insufficientIngredients(["feather": 2])) && eng.stateHash() == before,
        "short ingredient returns exact shortage map and leaves inventory untouched"
    )
}

// 4. maxCraftable computes exact bottleneck across 3+ ingredients
do {
    let eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: ["r_arrow_bundle"],
        inventory: ["plank": 10, "iron_ingot": 4, "feather": 23], // 10/1=10, 4/1=4, 23/5=4 -> min=4
        availableStations: ["workbench"]
    )
    let maxCount = eng.maxCraftable(recipeID: "r_arrow_bundle")
    check(maxCount == 4, "maxCraftable finds exact bottleneck=4 across 3 ingredients (got \(maxCount))")
}

// 5. Batch craft deducts exact count * req and yields count * outputQuantity
do {
    var eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: ["r_arrow_bundle"],
        inventory: ["plank": 10, "iron_ingot": 4, "feather": 23],
        availableStations: ["workbench"]
    )
    let res = eng.craft(recipeID: "r_arrow_bundle", count: 4)
    check(
        res == .ok(outputItemID: "arrow", produced: 40) &&
        eng.inventory["plank"] == 6 &&
        eng.inventory["iron_ingot"] == nil &&
        eng.inventory["feather"] == 3 &&
        eng.inventory["arrow"] == 40,
        "batch craft x4 deducts exact multiples and yields 40 arrows"
    )
}

// 6. Locked recipe fails until prerequisites are unlocked in order
do {
    var eng = CraftingEngine(
        recipes: makeTechTree(),
        unlockedRecipes: [],
        inventory: ["wood_log": 10, "leather": 5],
        availableStations: ["workbench"]
    )
    let lockedFail = eng.craft(recipeID: "r_handle")
    let badUnlock = eng.unlock(recipeID: "r_handle") // missing r_plank
    let ok1 = eng.unlock(recipeID: "r_plank")
    let ok2 = eng.unlock(recipeID: "r_handle")
    check(
        lockedFail == .failed(.recipeLocked) && !badUnlock && ok1 && ok2,
        "tech-tree unlock enforces prerequisites before crafting"
    )
}

// 7. Recursive raw-material breakdown expands composite steel_sword down to base ores/logs
do {
    let eng = CraftingEngine(recipes: makeTechTree())
    // 1 steel_sword = 3 steel_ingot + 1 handle
    // 3 steel_ingot = 6 iron_ingot + 6 coal = (12 iron_ore + 6 coal) + 6 coal = 12 iron_ore + 12 coal
    // 1 handle = 2 plank + 1 leather = 1 wood_log + 1 leather (since 1 wood_log -> 2 planks)
    let res = eng.rawMaterialBreakdown(recipeID: "r_steel_sword", count: 1)
    let expected: [String: Int] = ["iron_ore": 12, "coal": 12, "wood_log": 1, "leather": 1]
    var matched = false
    if case .success(let map) = res, map == expected {
        matched = true
    }
    check(matched, "rawMaterialBreakdown expands steel_sword to exact base materials \(expected) (got \(res))")
}

// 8. Raw-material breakdown handles batch ceiling rounding (3 planks requires 2 wood_log crafts)
do {
    var recipes = makeTechTree()
    recipes.append(Recipe(
        id: "r_crate",
        outputItemID: "crate",
        outputQuantity: 1,
        ingredients: [Ingredient(itemID: "plank", quantity: 3)]
    ))
    let eng = CraftingEngine(recipes: recipes)
    let res = eng.rawMaterialBreakdown(recipeID: "r_crate", count: 1)
    var ok = false
    if case .success(let map) = res, map == ["wood_log": 2] {
        ok = true
    }
    check(ok, "rawMaterialBreakdown rounds up partial output batches (3 planks -> 2 wood_log crafts)")
}

// 9. DAG analyzer validates clean tech tree, produces valid topological order and unlock tiers
do {
    let recipes = makeTechTree()
    let report = RecipeGraphAnalyzer.analyze(recipes: recipes)
    let idx: [String: Int] = Dictionary(uniqueKeysWithValues: report.topologicalOrder.enumerated().map { ($1, $0) })
    var allPrereqsBefore = report.topologicalOrder.count == recipes.count
    for r in recipes {
        for p in r.prerequisiteRecipes {
            if (idx[p] ?? Int.max) >= (idx[r.id] ?? -1) {
                allPrereqsBefore = false
            }
        }
    }
    // Tier 0: r_iron_ingot, r_plank; Tier 1: r_arrow_bundle, r_handle, r_steel_ingot; Tier 2: r_steel_sword
    check(
        report.isValid &&
        allPrereqsBefore &&
        report.tiers.count == 3 &&
        report.tiers[0] == ["r_iron_ingot", "r_plank"] &&
        report.tiers[2] == ["r_steel_sword"],
        "DAG analyzer computes valid topological order and 3 exact unlock tiers (tiers=\(report.tiers))"
    )
}

// 10. Cycle detector catches circular crafting loop (A -> B -> A) and breakdown returns cycle error
do {
    let cyclicRecipes = [
        Recipe(id: "r_a", outputItemID: "item_a", ingredients: [Ingredient(itemID: "item_b", quantity: 1)]),
        Recipe(id: "r_b", outputItemID: "item_b", ingredients: [Ingredient(itemID: "item_a", quantity: 1)])
    ]
    let report = RecipeGraphAnalyzer.analyze(recipes: cyclicRecipes)
    let eng = CraftingEngine(recipes: cyclicRecipes)
    let breakdown = eng.rawMaterialBreakdown(recipeID: "r_a")
    var breakdownCaught = false
    if case .failure(.cycleDetected) = breakdown {
        breakdownCaught = true
    }
    check(
        !report.isValid && !report.craftCycles.isEmpty && breakdownCaught,
        "cycle detector catches circular item craft loop A -> B -> A safely without stack overflow"
    )
}

// 11. Cycle detector catches circular unlock prerequisite loop AND missing prerequisite ID
do {
    let broken = [
        Recipe(id: "r_x", outputItemID: "x", ingredients: [Ingredient(itemID: "raw", quantity: 1)], prerequisiteRecipes: ["r_y"]),
        Recipe(id: "r_y", outputItemID: "y", ingredients: [Ingredient(itemID: "raw", quantity: 1)], prerequisiteRecipes: ["r_x"]),
        Recipe(id: "r_z", outputItemID: "z", ingredients: [Ingredient(itemID: "raw", quantity: 1)], prerequisiteRecipes: ["r_nonexistent"])
    ]
    let report = RecipeGraphAnalyzer.analyze(recipes: broken)
    check(
        !report.isValid &&
        !report.prereqCycles.isEmpty &&
        report.missingPrerequisites == [MissingPrerequisite(recipeID: "r_z", missingPrereqID: "r_nonexistent")],
        "DAG analyzer catches prerequisite cycles and missing prerequisite IDs cleanly"
    )
}

// 12. Determinism: identical crafting workflows produce bit-identical state hashes
do {
    func runWorkflow() -> UInt64 {
        var eng = CraftingEngine(
            recipes: makeTechTree(),
            unlockedRecipes: ["r_plank", "r_iron_ingot"],
            inventory: ["wood_log": 5, "iron_ore": 20, "coal": 20, "leather": 3],
            availableStations: ["smelter", "workbench", "forge"]
        )
        _ = eng.unlock(recipeID: "r_handle")
        _ = eng.unlock(recipeID: "r_steel_ingot")
        _ = eng.unlock(recipeID: "r_steel_sword")
        _ = eng.craft(recipeID: "r_plank", count: 2)
        _ = eng.craft(recipeID: "r_handle", count: 1)
        _ = eng.craft(recipeID: "r_iron_ingot", count: 6)
        _ = eng.craft(recipeID: "r_steel_ingot", count: 3)
        _ = eng.craft(recipeID: "r_steel_sword", count: 1)
        return eng.stateHash()
    }
    let h1 = runWorkflow()
    let h2 = runWorkflow()
    check(h1 == h2, "identical crafting workflows yield bit-identical state hashes (\(String(h1, radix: 16)))")
}

// Benchmark for README: analyze a 120-recipe synthetic tech tree + run raw breakdowns
do {
    var bigTree: [Recipe] = []
    for i in 0..<120 {
        let prereqs = i == 0 ? [] : (i < 4 ? ["r_0"] : ["r_\(i / 2)", "r_\(i - 1)"])
        let ing = i < 10
            ? [Ingredient(itemID: "base_\(i % 4)", quantity: 2)]
            : [Ingredient(itemID: "item_\(i / 3)", quantity: 1), Ingredient(itemID: "base_\(i % 4)", quantity: 1)]
        bigTree.append(Recipe(id: "r_\(i)", outputItemID: "item_\(i)", outputQuantity: 1, ingredients: ing, prerequisiteRecipes: Array(Set(prereqs))))
    }
    let start = DispatchTime.now().uptimeNanoseconds
    var tierSum = 0
    for _ in 0..<200 {
        let rep = RecipeGraphAnalyzer.analyze(recipes: bigTree)
        tierSum += rep.tiers.count
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    print(String(format: "bench: 200 static DAG analyses of 120-recipe tree = %.1f us (%.2f us/analysis, tierSum=%d)", elapsedUs, elapsedUs / 200.0, tierSum))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
