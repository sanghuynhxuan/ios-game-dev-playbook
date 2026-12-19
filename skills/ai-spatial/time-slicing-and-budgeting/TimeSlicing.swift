import Foundation

protocol TimeSource { func now() -> Double }      // seconds

struct SystemClock: TimeSource {
    func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}
/// Deterministic clock for tests: only moves when you advance it.
final class FakeClock: TimeSource {
    private(set) var t: Double = 0
    func now() -> Double { t }
    func advance(_ dt: Double) { t += dt }
}

struct RunReport { var steps = 0; var spent = 0.0; var finished: [Int] = [] }

/// Runs many small resumable jobs under a per-frame time budget.
/// - Highest `priority` first; equal priorities take turns (least recently stepped first).
/// - At least `minSteps` steps run every frame, so a job whose single step is longer than the budget still progresses.
/// - If a frame overshoots the budget, the overshoot is subtracted from the next frame's budget (a debt, capped at one budget).
final class SliceScheduler {
    private struct Job { var id: Int; var priority: Int; var lastRun: Int; var step: () -> Bool }
    private var jobs: [Job] = []
    private var nextID = 0, tick = 0
    private var debt = 0.0
    let clock: TimeSource
    var minSteps = 1
    var jobCount: Int { jobs.count }

    init(clock: TimeSource) { self.clock = clock }

    /// `step` does a small chunk of work and returns true when the whole job is finished.
    @discardableResult
    func add(priority: Int = 0, _ step: @escaping () -> Bool) -> Int {
        nextID += 1; jobs.append(Job(id: nextID, priority: priority, lastRun: 0, step: step)); return nextID
    }
    func cancel(_ id: Int) { jobs.removeAll { $0.id == id } }

    func run(budget: Double) -> RunReport {
        var report = RunReport()
        let allowed = max(0, budget - debt)
        let start = clock.now()
        while !jobs.isEmpty {
            let used = clock.now() - start
            if report.steps >= minSteps && used >= allowed { break }
            var bi = 0
            for i in 1..<jobs.count {
                let a = jobs[i], b = jobs[bi]
                if a.priority > b.priority || (a.priority == b.priority && a.lastRun < b.lastRun) { bi = i }
            }
            tick += 1; jobs[bi].lastRun = tick
            let done = jobs[bi].step()
            report.steps += 1
            if done { report.finished.append(jobs[bi].id); jobs.remove(at: bi) }
        }
        report.spent = clock.now() - start
        debt = min(budget, max(0, report.spent - allowed))     // overshoot is paid back next frame
        return report
    }
}

/// Cheapest form of slicing: every agent thinks once every `slices` frames, spread evenly by index.
struct Stagger {
    let slices: Int
    func shouldUpdate(agent: Int, frame: Int) -> Bool { agent % slices == frame % slices }
    func agents(count: Int, frame: Int) -> StrideTo<Int> { stride(from: frame % slices, to: count, by: slices) }
}
