import Foundation

struct ChunkCoord: Hashable { var x: Int, y: Int }

enum ChunkState { case queued, loading, loaded }

/// Keeps a window of chunks around the player in memory.
/// - load when the chunk centre is within `loadRadius` (in chunks) of the player,
/// - unload only when it is farther than `loadRadius + hysteresis` (stops load/unload churn at the boundary),
/// - loads are queued, nearest first (with a small bias toward the movement direction), at most `maxInFlight` at once.
/// The actual loading is yours: call `completeLoad` when your async load finishes.
struct ChunkStreamer {
    let chunkSize: Float
    var loadRadius: Float           // in chunks
    var hysteresis: Float           // extra chunks before unloading
    var maxInFlight: Int
    var forwardBias: Float = 0.5    // chunks ahead of the player count as this much closer (starting guess)

    private(set) var state: [ChunkCoord: ChunkState] = [:]
    private(set) var queue: [ChunkCoord] = []          // waiting, sorted nearest first
    private(set) var inFlight: [ChunkCoord] = []
    private(set) var loadEvents = 0, unloadEvents = 0, cancelled = 0
    private var lastPlayer = SIMD2<Float>(0, 0)

    init(chunkSize: Float, loadRadius: Float, hysteresis: Float = 1.5, maxInFlight: Int = 2) {
        self.chunkSize = chunkSize; self.loadRadius = loadRadius; self.hysteresis = hysteresis; self.maxInFlight = maxInFlight
    }

    var loaded: [ChunkCoord] { state.filter { $0.value == .loaded }.map { $0.key } }

    private func centre(_ c: ChunkCoord) -> SIMD2<Float> { SIMD2((Float(c.x) + 0.5) * chunkSize, (Float(c.y) + 0.5) * chunkSize) }
    /// Distance in chunk units from the player to a chunk centre.
    func distance(_ c: ChunkCoord, player p: SIMD2<Float>) -> Float {
        let d = centre(c) - p; return (d.x * d.x + d.y * d.y).squareRoot() / chunkSize
    }
    func chunk(at p: SIMD2<Float>) -> ChunkCoord { ChunkCoord(x: Int((p.x / chunkSize).rounded(.down)), y: Int((p.y / chunkSize).rounded(.down))) }

    /// Call every frame (or at 5 to 10 Hz) with the player position.
    /// Returns chunks to unload now, and chunks whose load should start now (up to the free in-flight slots).
    mutating func update(player p: SIMD2<Float>) -> (unload: [ChunkCoord], startLoading: [ChunkCoord]) {
        let move = p - lastPlayer; lastPlayer = p
        let moveLen = (move.x * move.x + move.y * move.y).squareRoot()
        let dir = moveLen > 1e-4 ? move / moveLen : SIMD2<Float>(0, 0)

        // 1 unload far chunks, cancel queued ones that fell out of range
        var unload: [ChunkCoord] = []
        for (c, s) in state where distance(c, player: p) > loadRadius + hysteresis {
            switch s {
            case .loaded: unload.append(c)
            case .queued: cancelled += 1
            case .loading: break                         // in flight: discard on completion (see completeLoad)
            }
        }
        unload.sort { ($0.x, $0.y) < ($1.x, $1.y) }
        for c in unload { state[c] = nil; unloadEvents += 1 }
        let drop = Set(state.filter { $0.value == .queued && distance($0.key, player: p) > loadRadius + hysteresis }.map { $0.key })
        for c in drop { state[c] = nil }
        queue.removeAll { drop.contains($0) }

        // 2 queue new chunks inside the load radius
        let r = Int(loadRadius.rounded(.up)) + 1, pc = chunk(at: p)
        for y in (pc.y - r)...(pc.y + r) { for x in (pc.x - r)...(pc.x + r) {
            let c = ChunkCoord(x: x, y: y)
            if state[c] == nil && distance(c, player: p) <= loadRadius { state[c] = .queued; queue.append(c) }
        } }

        // 3 order the queue by priority: distance, minus a bonus for chunks ahead of the player
        func priority(_ c: ChunkCoord) -> Float {
            let d = centre(c) - p, len = max(0.0001, (d.x * d.x + d.y * d.y).squareRoot())
            let ahead = dir == .zero ? 0 : (d.x * dir.x + d.y * dir.y) / len
            return distance(c, player: p) - forwardBias * max(0, ahead)
        }
        let keyed = queue.map { ($0, priority($0)) }
        queue = keyed.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : ($0.0.x, $0.0.y) < ($1.0.x, $1.0.y) }.map { $0.0 }

        // 4 start loads while slots are free
        var start: [ChunkCoord] = []
        while inFlight.count < maxInFlight, !queue.isEmpty {
            let c = queue.removeFirst(); state[c] = .loading; inFlight.append(c); start.append(c); loadEvents += 1
        }
        return (unload, start)
    }

    /// Your async load finished. Returns false if the chunk is no longer wanted (player left): drop the data.
    @discardableResult
    mutating func completeLoad(_ c: ChunkCoord, player p: SIMD2<Float>) -> Bool {
        inFlight.removeAll { $0 == c }
        guard state[c] == .loading else { return false }
        if distance(c, player: p) > loadRadius + hysteresis { state[c] = nil; cancelled += 1; return false }
        state[c] = .loaded
        return true
    }
}
