# Input, UI and onboarding

Ten small, dependency-free Swift samples covering touch controls, adaptive layouts, UI state, onboarding, accessibility, localization, feedback routing and settings persistence. Every folder has a README guide, original Swift code (`Foundation` and `simd` only), a `main.swift` test suite that prints `all checks PASS` (and exits 1 on failure), and `render.py` with committed charts in `media/` where the topic is visual.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [virtual-joystick-and-gestures](virtual-joystick-and-gestures/) | Floating/fixed thumbstick with radial dead zone, power curve and tap/hold/swipe recogniser | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [aim-assist](aim-assist/) | Reticle slowdown, active-input pull, bullet magnetism, range falloff and target hysteresis | same, plus `render.py` |
| [safe-area-and-adaptive-layout](safe-area-and-adaptive-layout/) | Safe-area insets, anchored HUD, aspect-fit/fill, hybrid FOV and 44 pt hit-target checks | same, plus `render.py` |
| [menu-navigation-state](menu-navigation-state/) | Screen and modal stack, focus restoration, transition lock and deep-link routing | same |
| [tutorial-and-ftue-flow](tutorial-and-ftue-flow/) | Directed FTUE step graph, safe checkpoint resume, skip paths, stall hints and cycle check | same |
| [toast-and-popup-queue](toast-and-popup-queue/) | Priority modal queue, HUD toast slots, dedup, cooldown, rate limit, combat gate and TTL | same |
| [accessibility-options](accessibility-options/) | Reduce-motion scaling, AX3 text clamp, WCAG contrast and color-blindness palette simulation | same, plus `render.py` |
| [localization-plurals-and-layout](localization-plurals-and-layout/) | CLDR plural rules (EN/FR/VI/RU/AR), placeholder safety validator and pseudo-loc overflow test | same |
| [haptic-and-sound-feedback-map](haptic-and-sound-feedback-map/) | Semantic event to juice-tier audio/haptic/visual table with cooldowns and voice stealing | same |
| [settings-persistence](settings-persistence/) | Versioned JSON settings, v1 to v2 migration, range clamping, dirty flag and section reset | same |

All tuning numbers marked GUESS are starting points: test on real iPhone and iPad screens across portrait, landscape, Dark Mode and Dynamic Type sizes.
