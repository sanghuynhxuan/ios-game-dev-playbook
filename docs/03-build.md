# 03. Build

## 3.1 Day-one habits

- **Versioned saves with migration** from the first commit. You will change the schema.
- **Debug hooks in DEBUG builds only** (web: a global debug object; native: environment variables and launch arguments). Minimum set: jump to any level or zone, put the camera on any object, spawn one character alone (front, side, back), force win or lose, hold the loading screen. These make screenshot QA and art matching cheap. Example from one project: `CAM`, `SOLO`, `--biome-*`, `--hold-loading`.
- git from day one. `.gitignore` covers build folders, `node_modules`, archives, video files and test screenshots. Commit after every part.
- Record every hard invariant (things that crash or break rendering if "fixed") as a list in the project's own notes file, and reread it before touching the renderer or audio.

## 3.2 The "built" gate: three tests

The build is "done" when all three pass:

1. **Locale keys** match English (keys and placeholders).
2. **Fault tolerance**: corrupt save, no network, failed purchase.
3. **Screenshot of every scene** automatically.

Balance bots come last (see [09](09-balance-and-performance.md)), when the game is finished.

## 3.3 Fonts

Three roles: (1) a title font with identity, (2) a body font readable at 11 pt on the game background, (3) fixed-width digits for HUD numbers so values do not wobble. Only fonts whose license allows commercial use **and** app embedding (open font libraries; for free-download sites, only when a license file says so). No "personal use" or "demo" fonts. Save the license file. Embed in the bundle, do not download. Cover all your languages: if the title font lacks Cyrillic, pair a lookalike for Russian; ja, ko and zh-Hant use the system fonts at a matching weight. A script should check that every string in a locale has glyphs in the font declared for that language.

## 3.4 Licenses

Keep a `LICENSES.md` for every asset: where it came from, tool, terms. CC0 needs no in-app credit; MIT and CC BY do.

## 3.5 Changing numbers

Once the bot suite exists, any change to health, damage or price triggers a bot re-run with a before/after table in the docs. Do not balance by feel.

## 3.6 Assets from the manifest

If you are building a 3D game by code (cubes and cylinders), the engine will look like toy blocks. We learned this the hard way: creatures built from boxes were called "dumb squares" and rebuilt from scratch. Write the kit of curved forms (lathe, ellipsoid, tapered capsule, cloth with folds) **before the first creature**. Each character: a readable face, a silhouette recognizable when filled black, two or three materials, one color accent, and weapon, cape and hair as separate parts. Walking, attacking, getting hit and dying each need a pose of their own: a statue sliding along the road is not finished. See [04](04-visuals-lighting-effects.md).

Back: [02. Plan](02-plan.md). Next: [04. Visuals](04-visuals-lighting-effects.md)
