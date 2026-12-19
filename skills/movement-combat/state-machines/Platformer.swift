import Foundation

enum PState: Hashable {
    case alive                       // root of everything that can be hit
    case grounded, airborne          // composite states
    case idle, run, crouch           // children of grounded
    case jump, fall                  // children of airborne
    case hurt                        // child of alive
    case dead                        // terminal, outside alive
}

enum PEvent: Hashable {
    case moveStart, moveStop, crouchDown, crouchUp
    case jumpPress, leftGround, apex, land
    case hit, recover, die
}

func platformerParent(_ s: PState) -> PState? {
    switch s {
    case .idle, .run, .crouch: return .grounded
    case .jump, .fall: return .airborne
    case .grounded, .airborne, .hurt: return .alive
    case .alive, .dead: return nil
    }
}

func makePlatformer(log: @escaping (String) -> Void = { _ in }) -> StateMachine<PState, PEvent> {
    let m = StateMachine<PState, PEvent>(start: .idle)
    m.parent = platformerParent
    m.initial = [.alive: .grounded, .grounded: .idle, .airborne: .fall]

    // Transitions defined once on the parent are inherited by every child.
    m.table[.alive] = [.hit: .init(to: .hurt), .die: .init(to: .dead)]
    m.table[.grounded] = [
        .jumpPress: .init(to: .jump, guardFn: { $0 != .crouch }),   // cannot jump out of a crouch
        .leftGround: .init(to: .fall),
    ]
    m.table[.idle] = [.moveStart: .init(to: .run), .crouchDown: .init(to: .crouch)]
    m.table[.run] = [.moveStop: .init(to: .idle), .crouchDown: .init(to: .crouch)]
    m.table[.crouch] = [.crouchUp: .init(to: .idle)]
    m.table[.jump] = [.apex: .init(to: .fall)]
    m.table[.fall] = [.land: .init(to: .grounded)]            // composite target: resolves to idle
    m.table[.hurt] = [.recover: .init(to: .grounded), .hit: .init(to: .hurt)]   // hit again: restart the stun

    for s in [PState.alive, .grounded, .airborne, .idle, .run, .crouch, .jump, .fall, .hurt, .dead] {
        m.onEnter[s] = { log("enter \(s)") }
        m.onExit[s] = { log("exit \(s)") }
    }
    return m
}
