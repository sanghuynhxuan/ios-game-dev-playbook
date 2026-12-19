# Time slicing and budgeting

## What it is
Time slicing spreads expensive work (pathfinding, AI thinking, mesh building, loading) across many frames so no single frame spikes. A scheduler runs small resumable steps until a per-frame time budget is used, then stops and continues next frame. Frame time stays flat, so the game stays smooth.

![frame times with and without slicing](media/frametimes.png)

500 agents each cost 0.05 ms to think, all queued every 30 frames. Naive: a 25 ms spike (a visible hitch at 60 fps, budget 16.7 ms). Sliced with a 2 ms budget: the same work finishes in about 13 frames and the worst frame is 2.4 ms including 0.3 ms of other work.

## When to use / when not
Use it when work can be paused between steps and finishing a few frames late is fine: AI decisions, path requests, flow field builds, chunk generation, navmesh updates, line of sight checks.

Do not use it for work that must be done this frame (collision resolution, input), or when one step is itself longer than the frame (split the step, or move it to a background thread).

## How it works
- A job is a closure that does one small chunk and returns `true` when finished.
- Each frame call `run(budget:)`. It repeatedly picks a job and runs one step, checking the clock between steps, until the time used reaches the budget.
- Picking: highest `priority` first; equal priorities rotate (least recently stepped first), so jobs make fair progress.
- Guarantee: at least `minSteps` (default 1) step runs per frame even if one step is longer than the budget, otherwise a job with a 5 ms step and 2 ms budget would never run.
- Overshoot (a step that ran past the budget) becomes a debt subtracted from the next frame's budget, capped at one budget, so the average cost stays within the budget.
- `Stagger`: the cheapest slicing for periodic updates. Agent `i` thinks on frames where `i % slices == frame % slices`. No clock needed, perfectly even load.
- The clock is injected (`TimeSource`): `SystemClock` in the game, `FakeClock` in tests, so tests are deterministic.

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| AI budget | 1 to 2 ms of a 16.7 ms frame (about 10%) | measure on the slowest supported device |
| Step size | under 0.2 ms | the budget can overshoot by one step; small steps give tight control |
| Stagger slices | 4 to 10 (AI at 6 to 15 Hz on a 60 fps game) | |
| minSteps | 1 | raise if latency matters more than frame time |
| Priorities | player-facing jobs high (path for the selected unit), background low | |

Complexity: picking a job is O(jobs) per step (fine for tens of jobs; use a heap for thousands).

## Code walk-through
Files: `TimeSlicing.swift`, `main.swift` (tests, `--dump`).

The run loop:
```swift
let allowed = max(0, budget - debt)
while !jobs.isEmpty {
    let used = clock.now() - start
    if report.steps >= minSteps && used >= allowed { break }
    ... choose job (priority, then lastRun), run one step ...
}
debt = min(budget, max(0, report.spent - allowed))
```
The `minSteps` test sits before the budget test, which is what guarantees progress. The selection compares `priority` first and then `lastRun` (an increasing tick counter), which gives round robin among equals without a queue.

`Stagger.shouldUpdate(agent:frame:)` is one modulo.

## Pitfalls
- A single step longer than the budget: the guarantee makes it run anyway and the frame overshoots. Split big steps (one A* expansion batch of 50 nodes, not the whole search).
- No guarantee of progress: with a budget smaller than one step nothing ever runs.
- Reading the clock every tiny step costs time; step in chunks of at least a few microseconds of work.
- Using wall-clock time in tests makes them flaky. Inject the clock.
- State captured by a job changes while it sleeps (target moved, node freed). Re-validate at each step, ideally with [generation handles](../object-pooling/).
- Starvation: constant high priority jobs block everything else. Give low priority jobs an aging rule or a share of the budget.
- Spikes hidden elsewhere: slicing the AI does not help if the spike is garbage collection or asset loading. Profile first.
- Staggering by `agent % slices` clumps if ids are not spread evenly; hash the id for a better spread.

## How we test it
10 groups, prints `all checks PASS`, all on a fake clock:
- budget 1.0 with 0.4 steps runs 3 steps and spends 1.2 (overshoot is at most one step);
- a 5.0 step with a 1.0 budget still progresses one step per frame and the job completes;
- priority order; equal priorities alternate `a b a b a b`;
- finished ids reported once; cancel; jobs added later;
- debt carry: over 1000 frames the average cost is within the budget (without it, it would be 1.2);
- stagger: each agent exactly once per 4 frames, load per frame balanced within 1;
- 500 agents x 0.05 ms: worst frame within budget plus one step (instead of 25 ms), all done in about 13 frames;
- the system clock path completes, and fake clock runs are identical.

Run:
```
swiftc -O TimeSlicing.swift main.swift -o /tmp/slice && /tmp/slice
python3 render.py      # writes media/frametimes.png
```

## Try this
1. Change the budget to 0.5 ms and 8 ms in `--dump` and look at how the finish time and worst frame move.
2. Combine with [A*](../pathfinding-astar/): make a job that expands 100 nodes per step and measure path latency with 50 pending requests.
3. Add priority aging: bump a job's priority by one every 10 frames it did not run.
