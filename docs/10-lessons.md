# 10. Lessons log (real, with measurements)

Short entries, each from a real project. "Measured" means a number from a tool, "guess" means an estimate.

## Engines tried

| Engine | Outcome |
|---|---|
| three.js + native wrapper | Passed review without a 4.2 rejection. 60 fps on a 2022 Pro phone (measured). Process kills by memory were the recurring pain. |
| Swift + Metal, self-written | fps went from 30 to 55-58 on a 2022 Pro phone after fixing a PBR pass (measured). First art pass looked like cubes and had to be rebuilt. Our default for new games. |
| SpriteKit, SceneKit, RealityKit, Unity, Godot | Not used. Every statement about them is a guess. |

## Gameplay and balance

- A bot using one shared stand-off distance made short-range heroes time out every run. See [09](09-balance-and-performance.md).
- Tests that pass while the match never ends are worse than no test.
- A boss kill needs its own moment (slow motion, a title, a payoff), or the biggest event is flat.

## Art and 3D

- Fix the source, not the symptom: two rounds of mismatch with the concept means change the source of the model.
- Do not mass-produce models with one shared 4096 texture: 16 per sheet is the sweet spot ([04](04-visuals-lighting-effects.md)).
- Models from an image-to-3D tool often come out facing sideways, with metallic = 1, without normals, and with opaque glass. Add a prep step that fixes all four, run every time.
- Concept art of the held object swaps hands on the "back" view. Say which hand explicitly and inspect.
- Painted store backgrounds: "only sharpen" prompts keep layout; "redraw" prompts alter it.
- An image model has no idea about scale: write real sizes in meters into the manifest and into prompts, and use macro language for tiny props.

## Effects and lighting

See [04](04-visuals-lighting-effects.md), section 4.8 and 4.9, for the full list (flashlight burn, stacked glow, flash before tone mapping, ring sprites, packed flags).

## iOS and native

- Add a `.swift` or `.metal` file to a script-generated project: regenerate or the file is not built.
- Audio render callbacks off the main thread must be `nonisolated` in Swift 6.
- Reordered translation arguments without numbered placeholders crash on launch.
- A background capture script keeps its device lease alive only if it renews the lease itself.
- A web view silently reloading to the first screen is a memory kill, not a bug in your code.

## Store

- The 4.3 spam rule applies per account: names, fonts, colors, icons that look alike across your own apps hurt every one of them.
- Names built from popular fantasy words ("ember", "cinder") are heavily taken: 17 of 21 candidates collided in one check.
- A banner is uploaded as its own asset type with strict dimensions (3840x1646 or 5244x2950 PNG, no alpha in our case) and becomes active immediately.
- A design tool that exports HTML artboards replaced our uploaded images with blob URLs. Rebuild the crisp version by swapping blobs for your originals and screenshotting at the right device scale factor.

## Workflow

- Self-review everything. Do not send screenshots to people for approval halfway; send the finished build.
- Put what you did not verify in the report.
- Keep a TODO per game: list first, tick as you go, add what you find missing.
