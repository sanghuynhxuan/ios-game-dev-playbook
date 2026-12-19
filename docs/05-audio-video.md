# 05. Audio and video

Audio is half of how a game feels, and the cheapest place to look amateur. The bar we hold: **put your game next to the two biggest games of your genre. Yours must not sound cheaper.**

## 5.1 What to make

Minimum viable soundscape:

| Layer | Rule |
|---|---|
| Music per area | Each zone or level has its own track. Do not reuse one loop for the whole game. |
| Music states | Calm, tension, boss, win, lose. Switch on bar lines, or crossfade over 1 to 2 seconds. |
| Weapons and abilities | Every weapon and every hit type has its own sound, recognizable with the screen covered. |
| Repeated sounds | Random pitch offset of a few percent, a pool of 3 to 5 variants, and a cap on simultaneous voices. |
| Character voices | Wordless (grunts, breaths, laughs, pain) with one distinct voice per character. This avoids recording 12 languages. If you have real dialogue, add subtitles from your locale files. |
| UI | Hover, press, open, close, purchase, error. Tiny, dry, consistent family. |
| Ambience | A bed per area that sits under everything. |

Synthesis in code (Web Audio, AVAudioEngine) is fine for UI ticks and small collisions. Music and creature sounds almost always need real recorded or generated files to sound good.

## 5.2 Generating sound and music

- Write each sound as one short sentence with material and feeling: "bronze cannon, deep punchy boom, short smoky tail". Say length and whether it must loop.
- Put your style note in every prompt, plus the sentence "AAA quality, must not sound cheaper than <the two benchmark games>".
- Drive generation from a table of sound events taken from your effects table (action, telegraph, impact, aftermath, sound). Generate to that list, not to taste.
- AI music tools nearly always add a small intro and a fade-out, even when told not to. So **every track must be cut into a loop**. See [samples/audio/loudnorm_loop.py](../samples/audio/loudnorm_loop.py): it searches pairs of points whose short spectra match best, crossfades the seam, and normalizes loudness. Judge the seam by spectral flux: a seam value around the body average (ratio near 1) is inaudible.
- Short win and lose stingers are harder to get from some tools than 2 to 3 minute tracks. Have a fallback (a library with a clear commercial license, or compose from synthesized layers).
- Record every tool, date and license text in your `LICENSES.md`. Only ship what your terms allow for commercial use.

## 5.3 Mixing

- **Buses, not per-clip volumes.** Music, SFX, Ambience, UI, Voice. The settings sliders move buses. Anything routed straight to master bypasses the sliders.
- **Sliders in decibels.** Square the 0..1 slider, then convert to dB, and mute at 0. A raw linear slider puts most of the audible change in the bottom fifth. (Idea cross-checked against the audio skill in the repo credited in [CREDITS](../CREDITS.md).)
- **Loudness.** Normalize every file to one target so no track jumps out: about -18 LUFS integrated for handheld, true peak at or below -1.5 dBTP in our script. Streaming targets such as -14 LUFS are not game targets. Measure with `ffmpeg -i file -af ebur128=peak=true -f null -`.
- **Ducking.** Lower music for a moment under big impacts and voice, either with a sidechain or by tweening a dedicated duck bus.
- **Settings.** Music and SFX are separate sliders. Do not take over the user's music app unless the game needs to.
- **Interruptions.** After a phone call, Siri, or backgrounding, audio must resume by itself. Native: observe interruption and route-change notifications. Web: resume the audio context.
- **Threads.** In Swift 6, audio render callbacks and haptic callbacks run off the main thread. Mark them `nonisolated`. If you attach them to the main actor, the app crashes at runtime with no build warning.
- **Self-check list** before shipping: peak level, loudness, no clipping or distortion, no clipped starts or ends, loop seam does not click, right sound plays for the right event (check with an event log), every sound different enough to identify, spectrum and loudness comparable to benchmark games.
- You cannot hear. Record in-game audio and have a listening model or a human review it, and keep the event log as evidence.

## 5.4 Video: only two places

Video lives in only two places in the game: the loading screen background and an intro with a Skip button. Everywhere else, real gameplay.

![Loading loop](../assets/gif/loading-loop.gif)

**Loading loop:** 5 to 10 seconds, slow, seamless. One nearly still subject, locked or slowly drifting camera, only the environment moves. No montage, no cuts, no text. Method: generate with first frame equal to last frame (frame-to-frame mode) from one approved still, blend the last ten frames into the first, measure the seam, and test playback in the real WebKit or AVPlayer.

**Intro:** a short cinematic that tells how the story starts. Multiple shots, with sound effects, music and voice. The final shot lands on the first scene the player sees (same place, character, light). Always skippable. No burnt-in text: subtitles come from locale files.

**Prompts for video models must be self-contained for every shot.** Current models do not carry context. Never write "like the previous shot". Each prompt states:

1. Character: shape, face, clothing, colors, props, plus a reference image.
2. Place and time of day.
3. Action by beat with second marks.
4. Camera: shot size, lens, movement, angle.
5. Light and palette from your style note.
6. Atmosphere, sound and dialogue if any, duration.
7. What must NOT appear: text, logos, extra characters, costume changes.

Keep a `SHOTLIST.md` with one full prompt per shot before generating. Give the video model **photoreal re-paints** of your game characters as references (the model understands those better than stylized game art), one project per game with its own cast.

**App Store preview video** must be real gameplay captured in the app. Do not use generated video there.

## 5.5 Accessibility for effects and sound

Ship toggles: shake strength 0 to 100 percent, reduce flashing, reduce camera motion. With all three reduced and sound muted, the outcome of every action must still read. Cap screen flash (see [04](04-visuals-lighting-effects.md)), because stacked flashes can strobe.

Back: [04. Visuals](04-visuals-lighting-effects.md). Next: [06. iOS shell and frame rate](06-ios-shell-and-fps.md)
