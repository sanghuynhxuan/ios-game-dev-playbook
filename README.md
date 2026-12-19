# iOS Game Dev Playbook

A practical, opinionated pipeline for shipping **iOS games built with Swift + Metal** as a solo developer working with AI tools. It covers the whole path: picking a market, a prototype, planning, building, art (lighting, effects, 3D), audio, video, the iOS shell and frame rate, App Store Connect and store art, the website, and balancing with bots.

It is written from games that actually went to the App Store, with measured numbers where we have them. Anything not measured is marked as a **guess**.

![Racing](assets/gif/sucrosia-race.gif)

*From a shipped kart racer. Clip: [assets/video/sucrosia-gameplay.mp4](assets/video/sucrosia-gameplay.mp4)*

| | |
|---|---|
| ![](assets/img/racing-2.jpg) | ![](assets/img/garage.jpg) |

## Skills library

[**55 skills with guides, code, tests and renders**](skills/README.md): movement and combat, AI and spatial structures, rendering maths, systems, procedural content and audio.

## The phases

| # | Page | What you get |
|---|---|---|
| 1 | [Market research and prototype](docs/01-research-and-prototype.md) | Six measurements, the four-question GO gate, a headless-first prototype |
| 2 | [Plan](docs/02-plan.md) | Engine choice, naming with collision checks, monetization, retention, server, languages |
| 3 | [Build](docs/03-build.md) | Saves, debug hooks, the three-test "built" gate, fonts, licenses |
| 4 | [Visuals, lighting, effects](docs/04-visuals-lighting-effects.md) | Asset manifest, concept to 3D, sheet-of-16, lighting bugs, layered effects, game feel |
| 5 | [Audio and video](docs/05-audio-video.md) | Sound design, loops, loudness, ducking, loading loops, video prompts |
| 6 | [iOS shell, fps, graphics tiers](docs/06-ios-shell-and-fps.md) | Locked frame rate, automatic step-down, thermals, memory |
| 7 | [App Store Connect and store art](docs/07-asc-and-store-art.md) | Submission order, panorama screenshots, banner, featuring |
| 8 | [Website](docs/08-website.md) | A site built from game data, with sound and motion |
| 9 | [Balance, performance, final QA](docs/09-balance-and-performance.md) | The bot suite, real-device measurements, regression |
| 10 | [Lessons log](docs/10-lessons.md) | Traps and numbers |
| 11 | [Cookbook: materials, light, tone mapping](docs/11-cookbook-materials-and-light.md) | Rendered comparisons you can reproduce |
| 12 | [Cookbook: gameplay feel](docs/12-cookbook-gameplay-feel.md) | Fixed step, coyote time, buffer, hit stop, shake, tested |

## Runnable samples

All code here is original. Each sample has a self-check you can run.

| Sample | Run | Shows |
|---|---|---|
| [balance-bots](samples/balance-bots) | `swiftc -O balance.swift -o b && ./b` | A bot suite (lazy, one-trick, missing pillar, decent) with pass/fail targets |
| [frame-governor](samples/frame-governor) | `swiftc FrameGovernor.swift main.swift -o fg && ./fg` | Locked fps, quality tiers, automatic and thermal step-down, UIKit wiring |
| [fx](samples/fx) | `swiftc FxTimeline.swift main.swift -o fx && ./fx` | Seekable effect timeline, hit stop, capped flash, deterministic shake; `Lighting.metal` snippets (not compile-checked, see its README) |
| [image-jobs](samples/image-jobs) | `python3 run_jobs.py jobs --dry-run` | One JSON per model call, resumable batch generation |
| [sheet-cut](samples/sheet-cut) | `python3 cut_sheet.py x out --demo` | Cut sprite sheets by empty gaps (needs Pillow) |
| [audio](samples/audio) | `python3 loudnorm_loop.py x out.wav --demo` | Find a loop, crossfade the seam, normalize to -18 LUFS (needs ffmpeg, numpy) |
| [locale-check](samples/locale-check) | `python3 check_locales.py --demo` | Catches reordered placeholders that crash at launch |
| [render-demos](samples/render-demos) | `python3 render.py out` | Renders the material, tone map, light falloff and layered-effect images used in the cookbook (numpy + Pillow) |
| [gameplay-feel](samples/gameplay-feel) | `swiftc -O GameFeel.swift main.swift -o gf && ./gf` | Fixed step, coyote time, input buffer, hit stop, trauma shake, smoothing, with 12 checks |
| [asc](samples/asc) | `python3 asc_client.py --selftest` | App Store Connect API token with only `openssl`, no keys in the repo |

## Principles that run through every page

1. Choose by market, then make the art good enough to compete with the top two games of the genre.
2. Plans, rules and bots are written before code that depends on them.
3. Measure on a real phone. Simulator numbers do not count for performance.
4. Say MEASURED or GUESS next to every number.
5. When something misses twice, change the source, not the tweak.

## License

Code: [MIT](LICENSE-CODE). Text and images: [CC BY 4.0](LICENSE-CONTENT). See [CREDITS](CREDITS.md) for what we learned from and the licenses of those projects. Game art shown here belongs to the author's own released games and is shared under CC BY 4.0 for illustration of the process.

Contact: support@sanghuynhxuan.com
