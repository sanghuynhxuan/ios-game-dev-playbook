# crafting-and-recipe-graph

## What it is

A data-driven crafting engine and static recipe/tech-tree DAG analyzer in pure Swift. It supports multi-ingredient recipes, non-consumed workstation requirements, unlock prerequisites, exact bottleneck calculation (`maxCraftable`), atomic single and batch crafting, recursive raw-material expansion with batch ceiling rounding, and static cycle/missing-prerequisite validation with deterministic topological unlock tiers.

## When to use / when not

Use it in survival games, RPGs, factory/automation builders, and base builders where recipes form multi-tier crafting chains and tech trees. Running the static DAG analyzer during asset import or CI catches broken prerequisite typos and infinite craft loops before players ever see a build.

Do not use it if your crafting is a fixed 1-step shop trade with no intermediate components or unlock tree, or if you need multi-output / probabilistic loot-table recipes (extend `Recipe` to emit `[OutputEntry]` and inject a seeded RNG if you need random bonus crafts).

## How it works

1. **Ingredient aggregation and atomic crafting**: `Recipe.aggregatedIngredients()` collapses duplicate ingredient lines into a single `[itemID: quantity]` map. `craft(recipeID:count:)` checks recipe existence, unlock status, required workstation presence (stations are never consumed), and full stock for every ingredient before mutating anything. If any ingredient is short, it returns `.failed(.insufficientIngredients(shortages))` with exact missing counts and leaves `inventory` untouched.
2. **Exact `maxCraftable`**: returns `0` if locked or missing a workstation; otherwise computes `min(inventory[id] / perCraft)` across all aggregated ingredients.
3. **Recursive raw-material breakdown**: expands any composite recipe down to raw base items (items with no producing recipe). When a sub-recipe yields `Q > 1` items per craft and `needed` units are required, it computes exact integer batch count `subCrafts = (needed + Q - 1) / Q`. A `visiting` call stack catches crafting cycles cleanly without overflowing the stack.
4. **Static DAG analysis (`RecipeGraphAnalyzer.analyze`)**:
   - Reports every `prerequisiteRecipes` ID absent from the catalog.
   - Runs Kahn's algorithm with alphabetical tie-breaking to produce a deterministic `topologicalOrder` and parallel unlock `tiers` (Tier 0 = no prerequisites, Tier `k` = `max(prereq tier) + 1`).
   - Runs 3-color DFS on both prerequisite edges and item-to-ingredient crafting edges to report exact cycle paths (`item_a -> item_b -> item_a`).

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Sample tech-tree depth | `3 tiers` (`6 recipes`) | GUESS | Raw -> intermediate -> steel sword |
| Arrow bundle output batch size | `10 arrows / craft` | GUESS | Typical ammo batch multiplier |
| `maxCraftable` (`10 plank`, `4 iron_ingot`, `23 feather` @ `1/1/5`) | `4 crafts` (`40 arrows`) | MEASURED | Bottlenecked on `iron_ingot` and `feather` (`23 / 5 = 4`) |
| `r_steel_sword` raw breakdown | `12 iron_ore, 12 coal, 1 wood_log, 1 leather` | MEASURED | Expands 3 steel ingots + 1 handle cleanly |
| Batch ceiling rounding (`r_crate`: `3 planks`, `1 log -> 2 planks`) | `2 wood_log` | MEASURED | `ceil(3 / 2) = 2` crafts |
| 200 DAG analyses of 120-recipe tree (Apple Silicon laptop class) | `269.17 us/analysis` (`53.83 ms` total) | MEASURED | Fast enough to run on every hot-reload of recipe JSON |

## Code walk-through

```swift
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
```

Iterating ingredients in sorted key order keeps cycle reports deterministic, and tracking `visiting` catches circular recipes in O(depth) time before recursion can blow the stack.

## Pitfalls

1. **Consuming ingredients one by one before checking the rest.** If ingredient #1 is deducted and ingredient #3 is short, players lose materials on a failed craft. Always validate every ingredient first and commit only when `shortages.isEmpty`.
2. **Ignoring duplicate ingredient entries in designer data.** If a recipe lists `wood: 2` twice, naive per-entry checks pass when the player only owns `2` instead of `4`. Aggregate ingredients by `itemID` before checking or deducting.
3. **Allowing circular craft loops to slip into shipping data.** A recycle recipe (`iron_bar -> 2 scrap` plus `2 scrap -> iron_bar`) creates an infinite XP or crafting loop and crashes naive recursive material tooltips. Run `RecipeGraphAnalyzer.analyze` as a build-time gate.
4. **Using floating-point division in raw-material breakdown.** Saying `3 planks = 1.5 wood_log` misleads players who must spend `2` whole logs to craft `4` planks. Use integer ceiling division `(needed + Q - 1) / Q` for exact craft counts.
5. **Conflating workstations with consumable ingredients.** Putting `"forge"` inside `ingredients` deletes the player's forge on the first sword craft. Keep non-consumed tools and stations in a separate `requiredStation` field.

## How we test it

Compile and run with:

```sh
swiftc -O -swift-version 5 CraftingGraph.swift main.swift -o /tmp/t_craft && /tmp/t_craft && rm -f /tmp/t_craft
```

The 12 checks in `main.swift` verify: valid crafting and non-consumed workstations, missing workstation blocking with zero mutation, atomic rollback and shortage map on insufficient ingredients, exact `maxCraftable` bottleneck across 3 ingredients, batch crafting quantities, prerequisite-gated unlocking, recursive raw-material breakdown for `r_steel_sword`, batch ceiling rounding (`3 planks -> 2 wood_log`), DAG topological order and exact 3-tier layout, circular craft loop (`A -> B -> A`) detection in both analyzer and breakdown, circular prerequisite and missing prerequisite detection, and workflow hash determinism.

## Try this

1. Support multiple recipes producing the same item (for example, smelting iron from scrap vs ore) by updating `rawMaterialBreakdown` to accept a preferred-recipe selector or choose the recipe with fewest total raw inputs.
2. Add a `craftWithAutoSubcrafts(recipeID:)` helper that uses the player's existing intermediate items first and automatically crafts only the missing sub-components (rolling back atomically if any raw base material is short).
3. Add a `surplus` dictionary output to `rawMaterialBreakdown` so when crafting `r_crate` (3 planks from 2 logs = 4 planks), the UI can report `1 leftover plank`.
