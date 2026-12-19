# 06. iOS shell, frame rate, graphics tiers

## 6.1 The shell

- Full screen, status bar hidden, HUD placed by safe area so it clears the Dynamic Island and home indicator. Window background color equals the game's.
- **Keep the screen awake while playing.** Set `UIApplication.shared.isIdleTimerDisabled = true` when entering gameplay and again every time the app returns to foreground. (Surprisingly many games forget this. In an internal audit of nine projects, none had it.)
- iPhone only (`TARGETED_DEVICE_FAMILY = 1`) keeps your QA surface small. Smoke test on iPad compatibility mode once at the end: it opens, plays a level, no crash.
- Ask for an App Store review only with `requestReview`, right after a moment of triumph (hard level cleared, boss down, new record), never on first launch, mid-match or next to a purchase screen, at most once per version. Never draw your own "do you like the game?" prompt first (Apple guideline 5.6.1).
- Never ship debug screens or test flags.

## 6.2 Frame rate: lock it, do not uncap it

**Steady beats high.** A locked 30 looks better than 40 to 60 wandering. On Apple platforms set a frame rate range with minimum = maximum = preferred.

```swift
link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
```

Defaults by game type:

| Type | Default | Note |
|---|---|---|
| Real-time (action, shooter, racing, MOBA, platformer, runner) | 60 | Optimize until a real phone holds 60 in the heaviest scene. Locking 30 in an action game felt laggy. |
| Slow (puzzle, turn-based, cards, management, idle) | 30 | Player may choose 60 if the device holds it. |

ProMotion (90 or 120) needs `CADisableMinimumFrameDurationOnPhone` in Info.plist. Enable only if your measurements show headroom.

## 6.3 Graphics tiers

Provide at least Low, Medium, High (very heavy 3D games may add Ultra) and an independent fps choice. Write the table of what each tier changes before building: render scale (for example 0.6, 0.8, 1.0, with upscaling), shadows, particle count, post effects, props, draw distance. Rules:

- **Low reduces particle count, not effect layers.** An effect must keep its identity on every tier.
- Default tier by device class: newest Pro chips High, mid-range Medium, old Low. Low must hold the target fps in the heaviest scene on the oldest supported device.
- A game that holds full fps at High on a real device may ship a single tier and rely on automatic step-down.
- **Automatic step-down:** if frames run slower than the chosen fps for a couple of seconds, reduce render scale in small steps toward about 0.6, then particles and shadows. Give it back after about ten comfortable seconds. These cuts are temporary and never overwrite what the player picked.
- **Thermals:** read `ProcessInfo.processInfo.thermalState`. At `.serious` step down temporarily; at `.critical` or Low Power Mode lock 30.
- Each tier needs its own floor: if the bottleneck is shadows or geometry, lowering resolution stops helping and only blurs.

A tested, UIKit-free implementation of exactly this policy is in [samples/frame-governor](../samples/frame-governor).

Measure on a **real phone**, per tier: average fps, 95th percentile frame time, temperature after 15 minutes, memory. Simulator numbers do not count.

## 6.4 Memory and size

- Compress large 3D textures to ASTC 4x4 (ImageIO on Apple platforms can encode it); avoid ASTC 8x8 on art with hard outlines. One game dropped texture RAM from 954 MB to 239 MB and model memory from 99 MB to 57 MB.
- Run mesh decimation on glTF files (for example `gltfpack`) to your triangle budget, then screenshot to verify.
- Size textures to their on-screen size. Keep UI art as PNG in the asset catalog. Aim for an app thinning download under 200 MB.

## 6.5 If you ship a web view

A web game inside a native shell is possible, and one shipped fine (no 4.2 problem), but you must prove it is not a repackaged website.

- Everything in the bundle, fully playable offline, web feel disabled (text selection, long-press menus, rubber banding, zoom), at least three real native features (StoreKit, Game Center, haptics, local notifications). Explain them in review notes.
- Plugin registration trap: your scene delegate must create **your** view controller subclass, not the stock bridge controller, or custom plugins are silently not registered on device.
- Hide the status bar through both Info.plist keys and by disabling the scroll view edge effects on newer iOS.
- Persist saves to native preferences too: web local storage can be wiped.
- **The silent killer:** the system kills the web content process when memory passes a threshold (about 1.7 GB on one mid-range phone) and the game seems to "return to the first screen". Measure the process footprint with Instruments (Activity Monitor template). Things that helped: dropping decoded CPU copies of images after upload to the GPU, shrinking model textures on phones, avoiding huge CSS shadows inside transformed layers.
- Switch to native when, on the lowest tier, oldest device, heaviest scene, a 15-minute run shows any of: more than 25 percent of frames at 40 ms or worse; p99 above 66 ms; more than 10 ms per second of overshoot beyond 33.3 ms; repeated content process kills.

## 6.6 Native Swift + Metal traps

- If your Xcode project is generated by a script, re-run it after adding any `.swift` or `.metal` file, or the file is not in the build.
- Use one consistent winding and outward normals for all hand-built meshes. Wrong facing shows as black faces or inverted shadows, only from some camera angles.
- Test purchases with a StoreKit configuration file inside unit tests: buy, restore, refund. No sandbox account needed.
- Never press buy or restore on a real phone. Use the simulator for that.
- On simulators: only dismiss the "Sign in to Apple Account" dialog with Cancel.
- Measure GPU with `commandBuffer.gpuStartTime/gpuEndTime` and a debug flag to turn passes off one by one. Compare at the same thermal state, because the state changes GPU clocks.
- Translation traps with `String(localized:)`: ternaries nested in string interpolation and strings in tuples are not extracted, so they stay English. And translations that reorder arguments must use numbered placeholders (`%1$lld`, `%2$@`) or the app crashes at launch (`%@` reads an integer). The checker in [samples/locale-check](../samples/locale-check) compares by position.
- Run a dev build with a large time-skip flag and screenshots can come out white: Debug builds are slow. Skip 30 seconds and wait 35.

## 6.7 Device discipline

If several people or agents share one machine: a lock tool so only one session owns a simulator at a time, with a lease that expires, plus a renew call inside any long capture loop (we lost a whole screenshot run when the lease expired and another session took the device). Never create or erase simulators from game sessions, and switch language via launch arguments rather than device settings.

Back: [05. Audio and video](05-audio-video.md). Next: [07. App Store Connect and store art](07-asc-and-store-art.md)
