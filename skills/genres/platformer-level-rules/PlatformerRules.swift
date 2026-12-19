import Foundation

public enum TileKind: Equatable {
    case empty
    case solid
    case oneWay
    case spike
    case checkpoint(Int)
    case coin
    case goal
}

public struct PlatformerConfig {
    public var gravity: Double = 38.0
    public var jumpSpeed: Double = 13.8
    public var moveSpeed: Double = 6.5
    public var groundAccel: Double = 55.0
    public var airAccel: Double = 36.0
    public var maxFallSpeed: Double = 20.0
    public var coyoteTime: Double = 0.10
    public var jumpBufferTime: Double = 0.10
    public var playerWidth: Double = 0.68
    public var playerHeight: Double = 0.90

    public init() {}
}

public struct PlayerInput {
    public var moveX: Double
    public var jumpPressed: Bool
    public var dropThrough: Bool

    public init(moveX: Double = 0.0, jumpPressed: Bool = false, dropThrough: Bool = false) {
        self.moveX = moveX
        self.jumpPressed = jumpPressed
        self.dropThrough = dropThrough
    }
}

public enum LevelStatus: String, Equatable {
    case playing
    case completed
}

public struct TileMap {
    public let width: Int
    public let height: Int
    public let tiles: [TileKind]
    public let spawnX: Double
    public let spawnY: Double

    /// Parses ASCII rows from top (y = height - 1) to bottom (y = 0).
    /// Legend: '#' solid, '=' one-way, '^' spike, 'C' coin, 'G' goal,
    /// 'S' spawn, '1'..'9' checkpoint id, '.' empty.
    public init(asciiRows: [String]) {
        let h = asciiRows.count
        let w = asciiRows.map { $0.count }.max() ?? 0
        self.width = w
        self.height = h
        var grid = Array(repeating: TileKind.empty, count: w * h)
        var sx = 1.5
        var sy = 1.0

        for (rowIdx, rowStr) in asciiRows.enumerated() {
            let ty = h - 1 - rowIdx
            for (tx, ch) in rowStr.enumerated() {
                let idx = ty * w + tx
                switch ch {
                case "#": grid[idx] = .solid
                case "=": grid[idx] = .oneWay
                case "^": grid[idx] = .spike
                case "C": grid[idx] = .coin
                case "G": grid[idx] = .goal
                case "S":
                    sx = Double(tx) + 0.5
                    sy = Double(ty)
                    grid[idx] = .empty
                case "1"..."9":
                    let cid = Int(String(ch)) ?? 1
                    grid[idx] = .checkpoint(cid)
                default:
                    grid[idx] = .empty
                }
            }
        }
        self.tiles = grid
        self.spawnX = sx
        self.spawnY = sy
    }

    public func tileAt(_ tx: Int, _ ty: Int) -> TileKind {
        if tx < 0 || tx >= width || ty < 0 || ty >= height {
            return .empty
        }
        return tiles[ty * width + tx]
    }

    public func tileIndex(_ tx: Int, _ ty: Int) -> Int {
        return ty * width + tx
    }
}

public struct PlayerState {
    public var x: Double
    public var y: Double
    public var vx: Double = 0.0
    public var vy: Double = 0.0
    public var grounded: Bool = false
    public var onOneWay: Bool = false
    public var coyoteTimer: Double = 0.0
    public var jumpBufferTimer: Double = 0.0
    public var dropThroughTimer: Double = 0.0
}

public struct PlatformerSimulation {
    public let map: TileMap
    public let config: PlatformerConfig
    public var player: PlayerState
    public var status: LevelStatus = .playing
    public var currentCheckpointId: Int = 0
    public var respawnX: Double
    public var respawnY: Double
    public var collectedCoins: Set<Int> = []
    public var savedCoins: Set<Int> = []
    public var deaths: Int = 0
    public var totalTime: Double = 0.0
    public var jumpCount: Int = 0

    public init(map: TileMap, config: PlatformerConfig = PlatformerConfig()) {
        self.map = map
        self.config = config
        self.respawnX = map.spawnX
        self.respawnY = map.spawnY
        self.player = PlayerState(x: map.spawnX, y: map.spawnY)
    }

    public var coinsCollectedCount: Int { collectedCoins.count }
    public var savedCoinsCount: Int { savedCoins.count }

    public mutating func step(input: PlayerInput, dt: Double) {
        guard status == .playing else { return }
        totalTime += dt

        let halfW = config.playerWidth * 0.5
        let h = config.playerHeight

        // 1. Horizontal acceleration and movement
        let targetVx = max(-1.0, min(1.0, input.moveX)) * config.moveSpeed
        let accel = player.grounded ? config.groundAccel : config.airAccel
        let maxDelta = accel * dt
        let diff = targetVx - player.vx
        if abs(diff) <= maxDelta {
            player.vx = targetVx
        } else {
            player.vx += (diff > 0 ? maxDelta : -maxDelta)
        }

        player.x += player.vx * dt
        // Clamp to map horizontal boundaries
        if player.x - halfW < 0.0 {
            player.x = halfW
            player.vx = 0.0
        } else if player.x + halfW > Double(map.width) {
            player.x = Double(map.width) - halfW
            player.vx = 0.0
        }

        // Resolve horizontal solid collisions
        resolveHorizontal(halfW: halfW, h: h)

        // 2. Forgiveness timers: coyote time and jump buffer
        if player.grounded {
            player.coyoteTimer = config.coyoteTime
        } else {
            player.coyoteTimer = max(0.0, player.coyoteTimer - dt)
        }

        if input.jumpPressed {
            player.jumpBufferTimer = config.jumpBufferTime
        } else {
            player.jumpBufferTimer = max(0.0, player.jumpBufferTimer - dt)
        }

        if player.dropThroughTimer > 0.0 {
            player.dropThroughTimer = max(0.0, player.dropThroughTimer - dt)
        }

        // 3. One-way drop-through or jump takeoff
        if input.dropThrough && player.grounded && player.onOneWay {
            player.y -= 0.05
            player.grounded = false
            player.onOneWay = false
            player.coyoteTimer = 0.0
            player.dropThroughTimer = 0.14
        } else if player.jumpBufferTimer > 0.0 && player.coyoteTimer > 0.0 {
            player.vy = config.jumpSpeed
            player.grounded = false
            player.onOneWay = false
            player.coyoteTimer = 0.0
            player.jumpBufferTimer = 0.0
            jumpCount += 1
        }

        // 4. Gravity and vertical integration
        let prevY = player.y
        player.vy = max(player.vy - config.gravity * dt, -config.maxFallSpeed)
        player.y += player.vy * dt

        // 5. Vertical resolution (solids and one-way platforms)
        resolveVertical(prevY: prevY, halfW: halfW, h: h)

        // 6. Trigger checks: coins, checkpoints, hazards, goal
        checkTriggers(halfW: halfW, h: h)
    }

    private mutating func resolveHorizontal(halfW: Double, h: Double) {
        let eps = 1e-4
        let minTx = Int(floor(player.x - halfW))
        let maxTx = Int(floor(player.x + halfW - eps))
        let minTy = Int(floor(player.y + eps))
        let maxTy = Int(floor(player.y + h - eps))

        if maxTy < minTy || maxTx < minTx { return }
        for ty in minTy...maxTy {
            for tx in minTx...maxTx {
                if map.tileAt(tx, ty) == .solid {
                    if player.vx > 0.0 {
                        player.x = Double(tx) - halfW
                        player.vx = 0.0
                    } else if player.vx < 0.0 {
                        player.x = Double(tx + 1) + halfW
                        player.vx = 0.0
                    }
                }
            }
        }
    }

    private mutating func resolveVertical(prevY: Double, halfW: Double, h: Double) {
        let eps = 1e-4
        let minTx = Int(floor(player.x - halfW + eps))
        let maxTx = Int(floor(player.x + halfW - eps))
        let minTy = Int(floor(player.y))
        let maxTy = Int(floor(player.y + h - eps))

        player.grounded = false
        player.onOneWay = false

        if maxTx < minTx || maxTy < minTy { return }

        // Solid collisions first
        for ty in minTy...maxTy {
            for tx in minTx...maxTx {
                if map.tileAt(tx, ty) == .solid {
                    if player.vy > 0.0 {
                        player.y = Double(ty) - h
                        player.vy = 0.0
                    } else {
                        player.y = Double(ty + 1)
                        player.vy = 0.0
                        player.grounded = true
                        player.onOneWay = false
                    }
                }
            }
        }

        // One-way platform landing (only when moving downward and crossing top surface from above)
        if !player.grounded && player.vy <= 0.0 && player.dropThroughTimer <= 0.0 {
            let footTyMin = Int(floor(player.y - 0.02))
            let footTyMax = Int(floor(prevY + 0.02))
            if footTyMax >= footTyMin {
                for ty in stride(from: footTyMax, through: footTyMin, by: -1) {
                    let topSurface = Double(ty + 1)
                    if prevY >= topSurface - 0.06 && player.y <= topSurface + eps {
                        var hitOneWay = false
                        for tx in minTx...maxTx {
                            if map.tileAt(tx, ty) == .oneWay {
                                hitOneWay = true
                                break
                            }
                        }
                        if hitOneWay {
                            player.y = topSurface
                            player.vy = 0.0
                            player.grounded = true
                            player.onOneWay = true
                            break
                        }
                    }
                }
            }
        }
    }

    private mutating func checkTriggers(halfW: Double, h: Double) {
        // Pit fall hazard
        if player.y < -1.0 {
            respawnAtCheckpoint()
            return
        }

        let left = player.x - halfW
        let right = player.x + halfW
        let bottom = player.y
        let top = player.y + h

        let minTx = max(0, Int(floor(left)))
        let maxTx = min(map.width - 1, Int(floor(right)))
        let minTy = max(0, Int(floor(bottom)))
        let maxTy = min(map.height - 1, Int(floor(top)))

        guard maxTx >= minTx && maxTy >= minTy else { return }

        var hitHazard = false
        for ty in minTy...maxTy {
            for tx in minTx...maxTx {
                let kind = map.tileAt(tx, ty)
                switch kind {
                case .coin:
                    let idx = map.tileIndex(tx, ty)
                    let cx0 = Double(tx) + 0.2
                    let cx1 = Double(tx) + 0.8
                    let cy0 = Double(ty) + 0.2
                    let cy1 = Double(ty) + 0.8
                    if right > cx0 && left < cx1 && top > cy0 && bottom < cy1 {
                        collectedCoins.insert(idx)
                    }
                case .checkpoint(let cid):
                    if cid > currentCheckpointId {
                        currentCheckpointId = cid
                        respawnX = Double(tx) + 0.5
                        respawnY = Double(ty)
                        savedCoins = collectedCoins
                    }
                case .spike:
                    // Forgiving inner hitbox for spikes
                    let sx0 = Double(tx) + 0.18
                    let sx1 = Double(tx) + 0.82
                    let sy0 = Double(ty)
                    let sy1 = Double(ty) + 0.62
                    if right > sx0 && left < sx1 && top > sy0 && bottom < sy1 {
                        hitHazard = true
                    }
                case .goal:
                    let gx0 = Double(tx) + 0.15
                    let gx1 = Double(tx) + 0.85
                    let gy0 = Double(ty)
                    let gy1 = Double(ty) + 0.95
                    if right > gx0 && left < gx1 && top > gy0 && bottom < gy1 {
                        savedCoins = collectedCoins
                        status = .completed
                        return
                    }
                default:
                    break
                }
            }
        }

        if hitHazard {
            respawnAtCheckpoint()
        }
    }

    public mutating func respawnAtCheckpoint() {
        deaths += 1
        player.x = respawnX
        player.y = respawnY
        player.vx = 0.0
        player.vy = 0.0
        player.grounded = false
        player.onOneWay = false
        player.coyoteTimer = 0.0
        player.jumpBufferTimer = 0.0
        player.dropThroughTimer = 0.0
        // Coins persisted up to last checkpoint stay collected; unbanked coins reset
        collectedCoins = savedCoins
    }
}

/// Deterministic lookahead playtest bot that navigates right toward the goal.
public struct PlatformerBot {
    private var prevWantedJump = false

    public init() {}

    public mutating func decide(sim: PlatformerSimulation) -> PlayerInput {
        let p = sim.player
        let map = sim.map
        let footTy = Int(floor(p.y + 0.05))
        let aheadX = Int(floor(p.x + 0.72))
        let aheadFarX = Int(floor(p.x + 1.15))

        var wantJump = false

        // 1. Solid wall immediately ahead
        if map.tileAt(aheadX, footTy) == .solid || map.tileAt(aheadX, footTy + 1) == .solid {
            wantJump = true
        }

        // 2. Spike immediately ahead on current floor
        if map.tileAt(aheadX, footTy) == .spike || map.tileAt(aheadFarX, footTy) == .spike {
            wantJump = true
        }

        // 3. Gap ahead while grounded (or inside coyote window): empty floor and spike/empty below
        let belowAhead = map.tileAt(aheadX, footTy - 1)
        let isSolidSupport = (belowAhead == .solid || belowAhead == .oneWay)
        if !isSolidSupport && (p.grounded || p.coyoteTimer > 0.0) {
            // Check if there is a spike or deep drop below the gap
            let below2 = map.tileAt(aheadX, footTy - 2)
            let below3 = map.tileAt(aheadX, footTy - 3)
            if belowAhead == .spike || below2 == .spike || below2 == .empty || below3 == .empty {
                wantJump = true
            }
        }

        // 4. Elevated one-way platform reachable above-ahead with coin or higher route
        if p.grounded {
            let currTx = Int(floor(p.x))
            let ahead2X = Int(floor(p.x + 1.5))
            if map.tileAt(currTx, footTy + 1) == .oneWay || map.tileAt(aheadX, footTy + 1) == .oneWay {
                wantJump = true
            } else if map.tileAt(ahead2X, footTy + 1) == .oneWay && map.tileAt(aheadX, footTy) == .empty {
                wantJump = true
            }
        }

        let jumpEdge = wantJump && !prevWantedJump
        prevWantedJump = wantJump
        return PlayerInput(moveX: 1.0, jumpPressed: jumpEdge, dropThrough: false)
    }
}

public func makeShowcaseCourse() -> TileMap {
    let rows = [
        "....................................",
        "....................................",
        "....................................",
        "...............................C..G.",
        ".........................2...#######",
        "...................C...====.........",
        ".......C..........===...............",
        "......===....1......................",
        ".S..#....^^.####..#####..###..^^....",
        "################..##################",
    ]
    return TileMap(asciiRows: rows)
}
