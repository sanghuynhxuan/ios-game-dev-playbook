# Animation and rigging

Four small, dependency-free Swift samples (`Foundation` and `simd` only) covering skeletal skinning and clip crossfading, analytic 2-bone IK and multi-joint FABRIK, phase-synchronized locomotion blend trees with animation events, and inertial secondary-motion spring bones with sphere-collider push-out. Shader topics include a `.metal` snippet labelled not compile-checked offline. Every folder has a README guide, original deterministic Swift code, a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed visuals in `media/`.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [skeletal-skinning-and-blending](skeletal-skinning-and-blending/) | Joint bind/inverse-bind palette, 4-bone LBS deformation, shortest-arc slerp crossfade and Metal snippet | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [inverse-kinematics-2bone-fabrik](inverse-kinematics-2bone-fabrik/) | Analytic 2-bone IK with pole vector (knee/elbow bend) and pinned multi-joint FABRIK solver | same, plus `render.py` |
| [animation-state-and-blend-tree](animation-state-and-blend-tree/) | 1D/2D locomotion blend trees, normalized phase sync, interrupt transitions and wrap-safe clip events | same, plus `render.py` |
| [secondary-motion-spring-bones](secondary-motion-spring-bones/) | Inertial Verlet/PBD hair and cape chains with stiffness, drag, wind and torso sphere collision | same, plus `render.py` |

Note: `skeletal-skinning-and-blending/skinning.metal` is **not compile-checked** because `xcrun -sdk macosx metal` reported a missing Metal toolchain on the authoring machine; compile it in Xcode before production use.
