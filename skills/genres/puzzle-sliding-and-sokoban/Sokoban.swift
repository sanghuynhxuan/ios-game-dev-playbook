import Foundation

// MARK: - Deterministic RNG

public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    public mutating func nextInt(upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(nextUInt64() % UInt64(upperBound))
    }
}

// MARK: - Core Types

public struct Cell: Hashable, Comparable, Codable {
    public var x: Int
    public var y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }

    public func moved(_ dir: Direction) -> Cell {
        Cell(x + dir.dx, y + dir.dy)
    }

    public func manhattan(to other: Cell) -> Int {
        abs(x - other.x) + abs(y - other.y)
    }

    public static func < (lhs: Cell, rhs: Cell) -> Bool {
        if lhs.y != rhs.y { return lhs.y < rhs.y }
        return lhs.x < rhs.x
    }
}

public enum Direction: Int, CaseIterable, Codable {
    case up = 0
    case right = 1
    case down = 2
    case left = 3

    public var dx: Int {
        switch self {
        case .up, .down: return 0
        case .right: return 1
        case .left: return -1
        }
    }

    public var dy: Int {
        switch self {
        case .up: return -1
        case .down: return 1
        case .left, .right: return 0
        }
    }

    public var opposite: Direction {
        switch self {
        case .up: return .down
        case .down: return .up
        case .left: return .right
        case .right: return .left
        }
    }

    public var symbol: String {
        switch self {
        case .up: return "U"
        case .right: return "R"
        case .down: return "D"
        case .left: return "L"
        }
    }
}

public struct MoveRecord: Equatable {
    public let direction: Direction
    public let previousPlayer: Cell
    public let movedBoxFrom: Cell?
    public let movedBoxTo: Cell?
}

public struct SolverState: Hashable {
    public let player: Cell
    public let boxes: [Cell] // Always sorted for canonical hashing
}

public struct Solution: Equatable {
    public let moves: [Direction]
    public let pushes: Int
    public let statesExpanded: Int
}

// MARK: - Sokoban Board

public struct SokobanBoard: Equatable {
    public let width: Int
    public let height: Int
    public var walls: [Bool]      // true = wall, false = floor
    public var goals: Set<Cell>
    public var boxes: [Cell]      // sorted canonical order
    public var player: Cell
    public var moveCount: Int = 0
    public var pushCount: Int = 0
    private var undoStack: [MoveRecord] = []

    public init(width: Int, height: Int, walls: [Bool], goals: Set<Cell>, boxes: [Cell], player: Cell) {
        self.width = width
        self.height = height
        self.walls = walls
        self.goals = goals
        self.boxes = boxes.sorted()
        self.player = player
    }

    /// Parses standard Sokoban ASCII notation:
    /// '#' wall, ' ' floor, '.' goal, '$' box, '*' box on goal, '@' player, '+' player on goal.
    public static func parse(_ lines: [String]) -> SokobanBoard {
        let height = lines.count
        let width = lines.map { $0.count }.max() ?? 0
        var walls = Array(repeating: true, count: width * height)
        var goals: Set<Cell> = []
        var boxes: [Cell] = []
        var player = Cell(1, 1)

        for (y, row) in lines.enumerated() {
            let chars = Array(row)
            for x in 0..<width {
                let ch: Character = x < chars.count ? chars[x] : "#"
                let c = Cell(x, y)
                switch ch {
                case "#":
                    walls[y * width + x] = true
                case " ":
                    walls[y * width + x] = false
                case ".":
                    walls[y * width + x] = false
                    goals.insert(c)
                case "$":
                    walls[y * width + x] = false
                    boxes.append(c)
                case "*":
                    walls[y * width + x] = false
                    goals.insert(c)
                    boxes.append(c)
                case "@":
                    walls[y * width + x] = false
                    player = c
                case "+":
                    walls[y * width + x] = false
                    goals.insert(c)
                    player = c
                default:
                    walls[y * width + x] = true
                }
            }
        }
        return SokobanBoard(width: width, height: height, walls: walls, goals: goals, boxes: boxes, player: player)
    }

    public func inBounds(_ c: Cell) -> Bool {
        c.x >= 0 && c.x < width && c.y >= 0 && c.y < height
    }

    public func isWall(_ c: Cell) -> Bool {
        guard inBounds(c) else { return true }
        return walls[c.y * width + c.x]
    }

    public func isFloor(_ c: Cell) -> Bool {
        inBounds(c) && !walls[c.y * width + c.x]
    }

    public func hasBox(at c: Cell) -> Bool {
        boxes.contains(c)
    }

    public var isSolved: Bool {
        !boxes.isEmpty && boxes.allSatisfy { goals.contains($0) }
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    // MARK: Forward Step & Undo

    /// Attempts to move the player one cell in `dir`, pushing a single box if present.
    /// Rejects moves into walls, double-box pushes, and pushing a box into a wall.
    @discardableResult
    public mutating func step(_ dir: Direction) -> Bool {
        let next = player.moved(dir)
        guard isFloor(next) else { return false }

        if let boxIdx = boxes.firstIndex(of: next) {
            let beyond = next.moved(dir)
            guard isFloor(beyond), !hasBox(at: beyond) else {
                return false // Wall or second box blocks push
            }
            let record = MoveRecord(
                direction: dir,
                previousPlayer: player,
                movedBoxFrom: next,
                movedBoxTo: beyond
            )
            boxes[boxIdx] = beyond
            boxes.sort()
            player = next
            moveCount += 1
            pushCount += 1
            undoStack.append(record)
            return true
        } else {
            let record = MoveRecord(
                direction: dir,
                previousPlayer: player,
                movedBoxFrom: nil,
                movedBoxTo: nil
            )
            player = next
            moveCount += 1
            undoStack.append(record)
            return true
        }
    }

    /// Reverts the most recent move or push, restoring exact prior state.
    @discardableResult
    public mutating func undo() -> Bool {
        guard let rec = undoStack.popLast() else { return false }
        player = rec.previousPlayer
        moveCount -= 1
        if let from = rec.movedBoxFrom, let to = rec.movedBoxTo {
            if let idx = boxes.firstIndex(of: to) {
                boxes[idx] = from
                boxes.sort()
            }
            pushCount -= 1
        }
        return true
    }

    // MARK: Static Dead-Square Detector

    /// True if `c` is a non-goal floor cell trapped in a 90-degree wall corner.
    public func isCornerDeadSquare(_ c: Cell) -> Bool {
        guard isFloor(c), !goals.contains(c) else { return false }
        let upW = isWall(c.moved(.up))
        let dnW = isWall(c.moved(.down))
        let lfW = isWall(c.moved(.left))
        let rtW = isWall(c.moved(.right))
        return (upW && lfW) || (upW && rtW) || (dnW && lfW) || (dnW && rtW)
    }

    /// Computes all simple static dead squares via exact reverse-push reachability from goals.
    /// Starting at every goal, a box at `dest` could have been pushed there from `src = dest - dir`
    /// only if both `src` (box) and `src - dir` (player behind box) are floor tiles.
    /// Any floor cell never reached by this reverse flood is statically dead: it automatically
    /// detects every non-goal corner, every goal-free wall segment, and every dead alcove.
    public func computeStaticDeadSquares() -> Set<Cell> {
        var alive: Set<Cell> = goals
        var queue: [Cell] = Array(goals).sorted()
        var head = 0

        while head < queue.count {
            let dest = queue[head]
            head += 1
            for dir in Direction.allCases {
                let src = dest.moved(dir.opposite)
                let playerStand = src.moved(dir.opposite)
                guard isFloor(src), isFloor(playerStand) else { continue }
                if !alive.contains(src) {
                    alive.insert(src)
                    queue.append(src)
                }
            }
        }

        var dead: Set<Cell> = []
        for y in 0..<height {
            for x in 0..<width {
                let c = Cell(x, y)
                if isFloor(c) && !alive.contains(c) {
                    dead.insert(c)
                }
            }
        }
        return dead
    }

    // MARK: Optimal Solvers (BFS and A*)

    /// Admissible heuristic: sum of each box's minimum Manhattan distance to any goal.
    /// Every move shifts at most one box by 1 Manhattan unit, so this never overestimates total moves.
    private func heuristic(boxes: [Cell], goalList: [Cell]) -> Int {
        var total = 0
        for b in boxes {
            var best = Int.max
            for g in goalList {
                let d = b.manhattan(to: g)
                if d < best { best = d }
            }
            if best < Int.max { total += best }
        }
        return total
    }

    /// Optimal unweighted BFS solver (minimum total moves), pruning static dead squares.
    public func solveBFS(maxExpanded: Int = 200_000) -> Solution? {
        let deadSquares = computeStaticDeadSquares()
        let start = SolverState(player: player, boxes: boxes.sorted())
        if start.boxes.allSatisfy({ goals.contains($0) }) {
            return Solution(moves: [], pushes: 0, statesExpanded: 0)
        }
        if start.boxes.contains(where: { deadSquares.contains($0) }) {
            return nil
        }

        var parent: [SolverState: (prev: SolverState, dir: Direction, pushed: Bool)] = [:]
        var visited: Set<SolverState> = [start]
        var queue: [SolverState] = [start]
        var head = 0
        var expanded = 0

        while head < queue.count && expanded < maxExpanded {
            let cur = queue[head]
            head += 1
            expanded += 1

            for dir in Direction.allCases {
                let nextP = cur.player.moved(dir)
                guard isFloor(nextP) else { continue }
                var nextBoxes = cur.boxes
                var pushed = false

                if let bIdx = nextBoxes.firstIndex(of: nextP) {
                    let beyond = nextP.moved(dir)
                    guard isFloor(beyond), !nextBoxes.contains(beyond), !deadSquares.contains(beyond) else {
                        continue
                    }
                    nextBoxes[bIdx] = beyond
                    nextBoxes.sort()
                    pushed = true
                }

                let nextState = SolverState(player: nextP, boxes: nextBoxes)
                if visited.contains(nextState) { continue }
                visited.insert(nextState)
                parent[nextState] = (cur, dir, pushed)

                if nextBoxes.allSatisfy({ goals.contains($0) }) {
                    return reconstructSolution(goalState: nextState, startState: start, parent: parent, expanded: expanded)
                }
                queue.append(nextState)
            }
        }
        return nil
    }

    /// Optimal A* solver (minimum total moves) using an admissible Manhattan-to-goal heuristic
    /// and static dead-square pruning.
    public func solveAStar(maxExpanded: Int = 200_000) -> Solution? {
        let deadSquares = computeStaticDeadSquares()
        let goalList = Array(goals).sorted()
        let start = SolverState(player: player, boxes: boxes.sorted())
        if start.boxes.allSatisfy({ goals.contains($0) }) {
            return Solution(moves: [], pushes: 0, statesExpanded: 0)
        }
        if start.boxes.contains(where: { deadSquares.contains($0) }) {
            return nil
        }

        struct PQNode {
            let f: Int
            let g: Int
            let seq: Int
            let state: SolverState
        }

        // Binary min-heap keyed by (f, -g, seq) for deterministic tie-breaking
        var heap: [PQNode] = []
        func higherPriority(_ a: PQNode, _ b: PQNode) -> Bool {
            if a.f != b.f { return a.f < b.f }
            if a.g != b.g { return a.g > b.g }
            return a.seq < b.seq
        }
        func heapPush(_ node: PQNode) {
            heap.append(node)
            var i = heap.count - 1
            while i > 0 {
                let p = (i - 1) >> 1
                if higherPriority(heap[i], heap[p]) {
                    heap.swapAt(i, p)
                    i = p
                } else {
                    break
                }
            }
        }
        func heapPop() -> PQNode {
            let top = heap[0]
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1
                    let r = l + 1
                    var best = i
                    if l < heap.count && higherPriority(heap[l], heap[best]) { best = l }
                    if r < heap.count && higherPriority(heap[r], heap[best]) { best = r }
                    if best == i { break }
                    heap.swapAt(i, best)
                    i = best
                }
            }
            return top
        }

        var gScore: [SolverState: Int] = [start: 0]
        var parent: [SolverState: (prev: SolverState, dir: Direction, pushed: Bool)] = [:]
        var seq = 0
        let h0 = heuristic(boxes: start.boxes, goalList: goalList)
        heapPush(PQNode(f: h0, g: 0, seq: seq, state: start))
        var expanded = 0

        while !heap.isEmpty && expanded < maxExpanded {
            let node = heapPop()
            let cur = node.state
            if let known = gScore[cur], node.g > known { continue }

            if cur.boxes.allSatisfy({ goals.contains($0) }) {
                return reconstructSolution(goalState: cur, startState: start, parent: parent, expanded: expanded)
            }
            expanded += 1

            for dir in Direction.allCases {
                let nextP = cur.player.moved(dir)
                guard isFloor(nextP) else { continue }
                var nextBoxes = cur.boxes
                var pushed = false

                if let bIdx = nextBoxes.firstIndex(of: nextP) {
                    let beyond = nextP.moved(dir)
                    guard isFloor(beyond), !nextBoxes.contains(beyond), !deadSquares.contains(beyond) else {
                        continue
                    }
                    nextBoxes[bIdx] = beyond
                    nextBoxes.sort()
                    pushed = true
                }

                let nextState = SolverState(player: nextP, boxes: nextBoxes)
                let ng = node.g + 1
                if let prevG = gScore[nextState], prevG <= ng { continue }
                gScore[nextState] = ng
                parent[nextState] = (cur, dir, pushed)
                seq += 1
                let h = heuristic(boxes: nextBoxes, goalList: goalList)
                heapPush(PQNode(f: ng + h, g: ng, seq: seq, state: nextState))
            }
        }
        return nil
    }

    private func reconstructSolution(
        goalState: SolverState,
        startState: SolverState,
        parent: [SolverState: (prev: SolverState, dir: Direction, pushed: Bool)],
        expanded: Int
    ) -> Solution {
        var dirs: [Direction] = []
        var pushes = 0
        var cur = goalState
        while cur != startState, let step = parent[cur] {
            dirs.append(step.dir)
            if step.pushed { pushes += 1 }
            cur = step.prev
        }
        dirs.reverse()
        return Solution(moves: dirs, pushes: pushes, statesExpanded: expanded)
    }

    // MARK: Guaranteed-Solvable Reverse-Pull Level Generator

    /// Generates a deterministic, guaranteed-solvable Sokoban level by placing boxes on goals
    /// and applying valid reverse pulls + walks, then verifying optimality with `solveAStar`.
    public static func generate(
        width: Int = 8,
        height: Int = 7,
        boxCount: Int = 2,
        reverseSteps: Int = 36,
        minSolutionMoves: Int = 8,
        seed: UInt64
    ) -> (board: SokobanBoard, solution: Solution) {
        var rng = SplitMix64(seed: seed)

        for _ in 0..<200 {
            var walls = Array(repeating: false, count: width * height)
            // Outer border walls
            for x in 0..<width {
                walls[x] = true
                walls[(height - 1) * width + x] = true
            }
            for y in 0..<height {
                walls[y * width] = true
                walls[y * width + (width - 1)] = true
            }
            // Add 2 to 4 interior obstacle walls to create tactical routing
            let interiorCount = 2 + rng.nextInt(upperBound: 3)
            var interiorCells: [Cell] = []
            for y in 2..<(height - 2) {
                for x in 2..<(width - 2) {
                    interiorCells.append(Cell(x, y))
                }
            }
            for _ in 0..<interiorCount where !interiorCells.isEmpty {
                let idx = rng.nextInt(upperBound: interiorCells.count)
                let wCell = interiorCells.remove(at: idx)
                walls[wCell.y * width + wCell.x] = true
            }

            // Collect interior floor tiles (avoid outer corners for goal variety)
            var floors: [Cell] = []
            for y in 1..<(height - 1) {
                for x in 1..<(width - 1) {
                    if !walls[y * width + x] {
                        floors.append(Cell(x, y))
                    }
                }
            }
            guard floors.count >= boxCount + 4 else { continue }

            // Place goals on random distinct floors
            var available = floors
            var goals: Set<Cell> = []
            var boxes: [Cell] = []
            for _ in 0..<boxCount {
                let idx = rng.nextInt(upperBound: available.count)
                let g = available.remove(at: idx)
                goals.insert(g)
                boxes.append(g)
            }
            boxes.sort()

            // Place player adjacent to one of the goals so reverse pulls can begin immediately
            var startCandidates: [Cell] = []
            for g in goals.sorted() {
                for dir in Direction.allCases {
                    let n = g.moved(dir)
                    if !walls[n.y * width + n.x] && !boxes.contains(n) {
                        startCandidates.append(n)
                    }
                }
            }
            guard !startCandidates.isEmpty else { continue }
            var player = startCandidates[rng.nextInt(upperBound: startCandidates.count)]

            // Perform reverse pulls and reverse walks
            var pullsDone = 0
            for _ in 0..<reverseSteps {
                // Collect valid reverse actions:
                // 1) Pull a box adjacent to `player` at `boxPos = player + dir` while stepping to `dest = player - dir`
                var pullActions: [(boxIdx: Int, newPlayer: Cell, newBox: Cell)] = []
                var walkActions: [Cell] = []

                for dir in Direction.allCases {
                    let back = player.moved(dir.opposite)
                    guard back.x > 0 && back.x < width - 1 && back.y > 0 && back.y < height - 1 else { continue }
                    guard !walls[back.y * width + back.x] && !boxes.contains(back) else { continue }

                    walkActions.append(back)
                    let front = player.moved(dir)
                    if let bIdx = boxes.firstIndex(of: front) {
                        pullActions.append((bIdx, back, player))
                    }
                }

                // Strongly prefer pulling boxes (75% chance when available) so boxes travel far from goals
                if !pullActions.isEmpty && rng.nextInt(upperBound: 100) < 75 {
                    let act = pullActions[rng.nextInt(upperBound: pullActions.count)]
                    boxes[act.boxIdx] = act.newBox
                    boxes.sort()
                    player = act.newPlayer
                    pullsDone += 1
                } else if !walkActions.isEmpty {
                    player = walkActions[rng.nextInt(upperBound: walkActions.count)]
                }
            }

            let offGoals = boxes.filter { !goals.contains($0) }.count
            guard pullsDone >= boxCount * 2, offGoals == boxCount else { continue }

            let candidate = SokobanBoard(
                width: width,
                height: height,
                walls: walls,
                goals: goals,
                boxes: boxes,
                player: player
            )
            if let sol = candidate.solveAStar(maxExpanded: 40_000), sol.moves.count >= minSolutionMoves {
                return (candidate, sol)
            }
        }

        // Deterministic fallback guaranteed solvable
        let fallback = SokobanBoard.parse([
            "########",
            "#  .   #",
            "#  $ # #",
            "# @$.  #",
            "#      #",
            "########",
        ])
        let sol = fallback.solveAStar()!
        return (fallback, sol)
    }

    /// Compact ASCII fingerprint for uniqueness checks.
    public func fingerprint() -> String {
        var out = ""
        for y in 0..<height {
            for x in 0..<width {
                let c = Cell(x, y)
                let isG = goals.contains(c)
                let isB = boxes.contains(c)
                let isP = (player == c)
                if isWall(c) { out.append("#") }
                else if isP && isG { out.append("+") }
                else if isP { out.append("@") }
                else if isB && isG { out.append("*") }
                else if isB { out.append("$") }
                else if isG { out.append(".") }
                else { out.append(" ") }
            }
            out.append("\n")
        }
        return out
    }
}
