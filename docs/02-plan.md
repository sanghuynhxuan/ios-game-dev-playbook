# 02. The plan (`ROADMAP.md`)

Every item in the roadmap is written as HAVE or REASON TO SKIP. Get one independent review of the plan (a second model or a human), apply it once, and move on. No review loops.

## 2.1 Technology: choose per game, there is no default engine

Answer three questions and record the answers:

1. **Where does the art come from?** (a) AI painted 2D: any engine. (b) 3D model files from a generator or a clearly licensed library: you need an engine that loads files with skeletons and animation. (c) Code-built 3D: only for a deliberately simple style (toy, paper, low poly), and you need a kit of curved forms from day one.
2. **How heavy is the scene?** Count moving objects, shadows, particles, session length (thermals).
3. **How will you try it?** Web gives an instant link. Native needs a build.

| Choice | Fits when | Costs |
|---|---|---|
| SpriteKit + SwiftUI | 2D, puzzle, casual | No web version to share |
| three.js + native wrapper | Moderate 3D, instant web test, loads model files | Must prove it is not a repackaged site; WebView memory; process kills |
| Swift + Metal, written yourself | Many units, custom post effects | You write everything; art can look like cubes; no web build |
| SceneKit, RealityKit, Unity, Godot | Model files, editor, or built-in physics | Check license, bundle size, build automation |

We ship Swift + Metal for new games: the web demo is ported 1:1 (including rendering) to native first, then features, then final art.

Measure on a real phone as early as the heaviest scene exists.

## 2.2 Naming (do it before choosing a bundle id)

Format: `Brand: <main keyword phrase>`, 30 characters maximum. The text under the icon is the short brand alone.

- The phrase after the colon comes from your keyword table: high popularity, difficulty you can still enter, and it must be **truthful** about the genre (guideline 2.3.7 forbids names that misrepresent).
- The brand must be **good and meaningful**: made of real words (or one old or Latin word players can guess), based on something that actually exists in the game (world, hero, enemy, core mechanic), with the right mood, easy to read and remember. Think of five candidates and write one sentence per candidate: meaning of the parts, why it fits this game. If the sentence is forced or needs a long explanation, drop it.
- **Check each candidate** and record measured results: (1) store search in several countries (US, JP, UK, DE, 50 results): no game or app with the same brand or one or two letters different; (2) Google Play and Steam: no same-name game; (3) trademark search classes 9 and 41: no live same or similar mark; (4) does not contain or imitate a famous game or company; (5) against your own other titles, so you never get a "same developer, copied app" flag.
- Real data point: for "Ember/Cinder + hold/keep/watch" tower-defense names, 17 of 21 candidates collided. Check Google Play by grepping the search HTML for titles and ids, and trademarks via the official trademark search API.
- Subtitle (30 chars) is the second keyword phrase and does not repeat words in the name. Keyword field (100 chars) repeats nothing from name or subtitle and contains no other brand. Measure keywords per country, do not machine-translate English.

## 2.3 Monetization: no template

From your competitors' table pick a mix that fits the genre. Write a table: product, price, reason, MEASURED or GUESSED, estimated revenue per player. Keep Restore for non-consumables. Avoid what the genre hates (pay to win, loot boxes, energy that blocks play). Ads and subscriptions only if numbers support them.

## 2.4 Retention

Choose what fits: daily (same-seed challenge, quests, streaks), weekly (leaderboards, events), bottomless (records, rare collectibles, levels, Game Center). Minimum for 1.0: one daily loop plus Game Center. Label AI opponents as such. Skip pure login gifts. Team play and real-time PvP only if the game fits, with server cost and empty-lobby risk written down.

## 2.5 Server (only if needed)

Request/response: a serverless function plus a SQL database. Real time: durable WebSocket objects with SQLite storage, no rented VPS. **Leaderboards and matches: the server replays the seed and move list to compute the score. Never trust a client-sent score.** Anonymous identity (id and key on device, auto-generated names, no free text names) with a "delete my online data" button. The game stays fully playable offline. Write estimated server cost per player per month, or the reason to skip.

## 2.6 Languages

Measured across 132 top US games: median 8.5 languages for paid games, 11 for top-grossing. English is the source: all text lives in locale files from the first line of code, and art contains no text except the logo. Default ten: en, de, fr, es, pt, it, ja, ko, zh-Hant, ru. Text-heavy games may ship eight and add the rest when analytics show players from those countries. The store listing can cover every language where you measured keywords, even ones the game itself does not translate yet.

## 2.7 Audience, devices, analytics

- Do not target the Kids category (no ads, no third-party analytics, parental gate required).
- iPhone only. No iPad or foldable layouts, no iPad store screenshots.
- Anonymous first-party analytics (no third-party SDK): first match done, region unlocked, D1, D7, paywall viewed, purchase. Declare it truthfully in App Privacy.

Next: [03. Build](03-build.md)
