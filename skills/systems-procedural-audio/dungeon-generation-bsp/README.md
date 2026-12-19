# dungeon-generation-bsp

## What it is

Rooms and corridors by **binary space partitioning**: cut the map into leaves, put one room in each leaf, then join sibling subtrees with L shaped corridors. A flood fill proves every room is reachable, and the same seed always gives the same map.

![three seeds](media/bsp-dungeons.png)

## When to use / when not

Use for roguelike floors, arena layouts, interior maps, any rectangular room-and-hall level that must be guaranteed solvable and cheap to generate.

Not for caves or organic shapes (see `cellular-automata-caves`), and not for hand tuned story levels. BSP rooms look rectangular and tidy; add decoration passes (pillars, irregular room carving) if that is not the look you want.

## How it works

1. **Split.** Start with the whole map. If a rectangle is at least `2 * minLeaf` wide or tall, cut it at a random point that leaves both halves at least `minLeaf`. Cut across the longer side so leaves stay near square. Recurse.
2. **Rooms.** In every leaf choose a room size between `minRoom` and the leaf size minus a margin, and a random position. The margin keeps a wall between neighbouring rooms, so rooms can never overlap.
3. **Connect.** Walk the tree bottom up. At each internal node pick one room from the left subtree and one from the right and dig an L corridor between their centers. Because every internal node adds exactly one link, the result is connected by construction (a spanning tree over the rooms).
4. **Verify.** Flood fill from any room, compare the count with all walkable tiles.

Tuning (starting guesses for a 64 x 40 map, adjust to your tile size):

| Parameter | Start | Effect |
|---|---|---|
| `minLeaf` | 12 | Smaller gives more, tighter rooms (7 to 15 rooms at 12, measured) |
| `minRoom` | 4 | Smallest room side |
| `margin` | 1 | Wall thickness between rooms |
| corridor | L shape | Add a random jog or width 2 for variety |

Measured over 300 seeds with the defaults: 7 to 15 rooms, always connected, 26 percent walkable on seed 7.

Add loops (not just a tree) by also linking a few random room pairs; a tree has dead ends and one path between rooms, loops give the player choices.

## Code walk-through

```swift
func split(_ n: Node) {
    let r = n.rect
    let canH = r.h >= p.minLeaf * 2, canV = r.w >= p.minLeaf * 2
    if !canH && !canV { return }
    let horizontal = canH && canV ? (r.h > r.w ? true : (r.w > r.h ? false : rng.below(2) == 0)) : canH
    if horizontal { let cut = rng.int(p.minLeaf...(r.h - p.minLeaf)); /* two children */ }
    else          { let cut = rng.int(p.minLeaf...(r.w - p.minLeaf)); /* two children */ }
    split(n.left!); split(n.right!)
}
func connect(_ n: Node) {                      // post order: children first
    guard let l = n.left, let r = n.right else { return }
    connect(l); connect(r)
    corridor(anyRoom(l), anyRoom(r))           // one link per internal node
}
```

All randomness goes through one `PCG32`, called in a fixed order, so the map is a pure function of `(params, seed)`. Never iterate a dictionary in the generator.

## Pitfalls

1. **Rooms touching their leaf border.** Without a margin two rooms merge into one blob and your overlap test fails. Keep `margin >= 1`.
2. **Corridor digs through a room.** L corridors only turn walls into floor, never the reverse, so a corridor crossing a room is harmless, but check it does not erase door tiles you placed.
3. **Min sizes that cannot fit.** `rng.int(a...b)` with `b < a` crashes. Clamp (`min(minRoom, maxW)`), and test tiny maps.
4. **Using the system RNG.** The same seed then gives different maps and bug reports are unreproducible.
5. **Trusting by construction.** Still flood fill in debug builds and in tests, because a later edit (adding decoration, doors, locks) can break connectivity.
6. **Start and exit too close.** Pick the exit by path distance (BFS), not by straight line. Here the farthest room is 115 steps away on seed 7.
7. **Generating on the main thread with large maps.** Even big maps are cheap, but do it before the loading screen ends.

## How we test it

12 checks: room count, rooms inside bounds, minimum size, no pair overlaps, flood fill count equals walkable count, every room center reachable, same seed same map, different seed different map, 300 seeds all connected with room counts in a sane range, walkable share between 15 and 55 percent, and the exit is far from the start.

```
swiftc -O Bsp.swift main.swift -o /tmp/bsp && /tmp/bsp
/tmp/bsp dump /tmp/bspdata && python3 render.py /tmp/bspdata media/bsp-dungeons.png
```

## Try this

1. Add loops: after connecting, link 2 random room pairs and assert the number of walkable cycles increased (compare edges minus nodes).
2. Put a locked door at the middle of the longest corridor, then place its key in a room reachable without crossing it. Test with flood fill that the key is on the start side.
3. Change `minLeaf` to 8 and plot rooms per seed for 300 seeds. How wide is the spread?
