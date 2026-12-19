# Movement and combat

Thirteen small, dependency-free Swift samples (Foundation only, every function takes `dt` explicitly) with a guide, a test program and, where it helps, a picture for each. Each folder has a `README.md`, the Swift source, a `main.swift` that prints "all checks PASS" (and exits with 1 on failure), and optionally `render.py` (Python 3 with Pillow) that regenerates the pictures in `media/`.

| Skill | What it covers | Run |
|---|---|---|
| [acceleration-and-friction](acceleration-and-friction/) | Ground and air acceleration, friction, ice, turn-around, overspeed | `swiftc -O Movement.swift main.swift -o accel && ./accel` |
| [jump-physics](jump-physics/) | Gravity from height and time, variable jump, coyote time, jump buffer | `swiftc -O Jump.swift main.swift -o jump && ./jump` |
| [squash-and-stretch](squash-and-stretch/) | Volume-preserving squash, spring settle, landing and launch deformation | `swiftc -O Squash.swift main.swift -o squash && ./squash` |
| [invincibility-frames](invincibility-frames/) | Hit invulnerability, blink, combo protection, stacking rules | `swiftc -O Hurtable.swift main.swift -o iframes && ./iframes` |
| [hitboxes-hurtboxes](hitboxes-hurtboxes/) | Frame data, active windows, one hit per swing, hit-stop | `swiftc -O FrameData.swift main.swift -o frames && ./frames` |
| [tunnelling-swept-collision](tunnelling-swept-collision/) | Fast objects passing through walls, swept AABB, sub-stepping | `swiftc -O Swept.swift main.swift -o swept && ./swept` |
| [state-machines](state-machines/) | Enum state machine with transitions, a platformer character example | `swiftc -O StateMachine.swift Platformer.swift main.swift -o sm && ./sm` |
| [camera-follow](camera-follow/) | Smooth follow, look-ahead, dead zone, frame-rate independent damping | `swiftc -O Camera.swift main.swift -o cam && ./cam` |
| [easing-library](easing-library/) | 16 easing curves with tests and a contact sheet | `swiftc -O Easing.swift main.swift -o ease && ./ease` |
| [tween-and-timeline](tween-and-timeline/) | Tweens, delays, sequences, parallel tracks, yoyo, time scaling | `swiftc -O Tween.swift main.swift -o tween && ./tween` |
| [knockback-and-launch](knockback-and-launch/) | Damage-scaled launch, drag, hit-stop, wall bounces | `swiftc -O Knockback.swift main.swift -o kb && ./kb` |
| [dash-and-dodge](dash-and-dodge/) | Dash curve, i-frame window, recharge, charges, input buffer | `swiftc -O Dash.swift main.swift -o dash && ./dash` |
| [melee-combo-system](melee-combo-system/) | Attack chains, cancel windows, buffered inputs, dodge cancel | `swiftc -O Combo.swift main.swift -o combo && ./combo` |

Pictures: `python3 render.py` inside a skill folder needs Pillow (`pip install pillow`) and uses the small shared helper in `_common/miniplot.py`.

All numbers in the guides marked "starting guess" are values that worked in our own tests, not universal constants: tune them by feel in your game.
