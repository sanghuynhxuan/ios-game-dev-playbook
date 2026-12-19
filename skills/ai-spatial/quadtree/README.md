# Quadtree

## What it is
A point quadtree: a square region that splits into four children when it holds too many points, so dense areas get small cells and empty areas stay as one big cell. It supports insert, remove, rectangle query and circle query. Use it when units are unevenly spread, where a uniform grid would waste cells.

![quadtree subdivision](media/quadtree.png)

The picture shows 350 clustered points. The yellow points are the hits of the red query rectangle; shaded leaves are the only ones the query had to open.

## When to use / when not
Use it when:
- the world is large and units cluster (towns, battles, loot piles);
- you need range queries over mostly static or slowly moving points (pickups, trees, spawn points);
- object density varies by orders of magnitude.

Do not use it when:
- thousands of units move every frame and are evenly spread: the [spatial hash grid](../spatial-hash-grid/) is cheaper to rebuild than a tree is to update;
- items have large extents (this tree stores points, not boxes: a loose quadtree or an AABB tree fits better);
- there are fewer than about 100 items: a plain array scan wins.

## How it works
- Each leaf holds up to `capacity` entries (default 8, a starting guess). Inserting the `capacity + 1` entry splits the leaf into four quadrants and redistributes the entries.
- A point on a split line goes to the upper/right child (`p.x >= midX`), so every point lives in exactly one leaf.
- `maxDepth` (default 10, a starting guess) stops infinite splitting when many points share a position. Past that depth a leaf may exceed capacity.
- Query descends only into nodes whose bounds touch the query region, then tests each entry exactly.
- Remove walks to the leaf, deletes the entry, then climbs back up: if all four children of a parent are leaves whose total fits in one leaf, they are merged. Without merging the tree only grows.
- Child nodes are allocated four at a time in a flat array; merged groups go onto a free list and are reused.

Complexity: insert and remove O(depth) (about log4 of n/capacity for spread data), query O(depth + nodes touched + hits). Worst case with `maxDepth` is bounded: O(maxDepth) per insert.

Tuning (starting guesses, measure with your own data):

| Parameter | Start | Effect |
|---|---|---|
| `capacity` | 8 | Smaller: deeper tree, fewer exact tests, more nodes. Larger: shallower, more tests per leaf. 4 to 16 all work. |
| `maxDepth` | 10 | Cell size at depth d is world / 2^d. Choose so the smallest cell is about your smallest unit radius. |
| Root bounds | whole level | Inserts outside are rejected (return false) rather than silently growing the tree. |
| Moving unit | remove + insert | Cheap for a few units; for a whole crowd rebuild the grid instead. |

## Code walk-through
Files: `Quadtree.swift`, `main.swift` (tests plus `--dump` for the renderer).

Choosing a child is two comparisons packed into an index 0 to 3:
```swift
return nodes[n].firstChild + (p.x >= mx ? 1 : 0) + (p.y >= my ? 2 : 0)
```
Insert descends to a leaf, appends, and splits if the leaf overflowed and has depth to spare:
```swift
if nodes[n].entries.count > capacity && nodes[n].depth < maxDepth { split(n) }
```
`split` redistributes the old entries and then recurses on any child that is itself over capacity (all points may fall in one quadrant).

Remove records the path from the root, so it can merge on the way back:
```swift
for parent in path.dropLast().reversed() {
    ... if any child has children, stop; if total > capacity, stop
    merge the four entry lists into the parent, mark it a leaf, push the child group on freeGroups
}
```
Circle queries prune with the squared distance from the centre to a node's rectangle (`Rect.distSq`), which is 0 when the centre is inside. That avoids a square root per node.

## Pitfalls
- Remove needs the position the entry was inserted with. If the unit moved and you pass the new position, the tree looks in the wrong leaf and returns false. Keep the old position, or do `remove(old)` then `insert(new)` in one function.
- Many identical points with no `maxDepth` recurse forever. Always cap depth.
- Forgetting to merge on removal makes the tree balloon: after a battle the tree keeps thousands of empty nodes and queries slow down.
- Using a `class Node` per node with child references looks tidy but costs an allocation per node and scatters memory. Flat arrays are friendlier to the cache and to ARC.
- Points exactly on a boundary: be consistent (`>=` goes up/right) in both insert and remove, or removes will miss.
- Queries that return arrays allocate each call; the callback style here avoids that. Reuse a scratch array if you need a list.
- A quadtree stores points. A big unit stored as its centre point will be missed by queries that overlap only its edge; inflate query radius by the largest unit radius.

## How we test it
`main.swift` has 10 groups of checks (about 19 assertions), prints `all checks PASS`:
- rect query and circle query equal brute force on 150 random queries each (circle centres even outside the world);
- remove half the entries, full-world query returns exactly the survivors;
- remove everything: tree merges back to one root node (`liveNodeCount == 1`), also after 5 fill/empty rounds (free-list reuse);
- 100 identical points are stored at max depth without hanging;
- out-of-bounds insert rejected; unknown id and wrong position not removed;
- points exactly on a split line are found; a moved entity is found only at the new place.

Run:
```
swiftc -O Quadtree.swift main.swift -o /tmp/qt && /tmp/qt
python3 render.py     # writes media/quadtree.png
```

## Try this
1. Change `capacity` to 1, 4, 16 in `render.py`'s dump (edit `main.swift`) and compare leaf counts and the number of leaves visited by the query.
2. Insert 100,000 points and time `query` against a brute-force scan; find the point count where the tree starts to win.
3. Make entries store a radius and test the query against `p +- r`. What breaks when a big unit straddles a split line?
