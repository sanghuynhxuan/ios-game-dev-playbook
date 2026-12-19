# 01. Market research and the playable prototype

## 1.1 Pick a game by market, not by mechanic

Do not ask "is this mechanic new and fun?". Ask "what are people already typing into the store search box?". A new mechanic is welcome, but wear it in a theme or genre that already has searchers. Research measures that **theme**, not the mechanic.

Run these six measurements. Each is mostly counting and lookups, so give them to cheap parallel workers (about 40 items each), and keep conclusions for yourself.

1. **Competitors.** Three to five keywords for the genre. Top 20 results each from the iTunes Search API (games genre id 6014): name, rating count, stars, last update, price, IAP type, ads or not.
2. **Reviews.** 300 to 500 reviews of the 3 to 5 biggest games (Apple RSS feeds, prefer 1 to 3 stars, last 12 months). Build three tables ranked by how often each point is mentioned: COMPLAINTS, REQUESTS, PRAISE, with a short quote each.
3. **Keywords.** Popularity and difficulty per phrase, from a keyword tool, US store first. Collect what players really type, and which phrases the top 10 already rank for. Store autocomplete (the search-hints endpoint, base word plus a..z) fills gaps and covers languages your tool lacks. Output: table of phrase, popularity, difficulty, top game using it. This feeds the app name later.
4. **Basic features.** What 3 of 5 top games have, plus everything in PRAISE. Each row: HAVE (free or paid) or REASON TO SKIP.
5. **Competitors' monetization.** In-app purchase lists of 8 to 10 biggest games and paid games that are alive: what they sell, each price, which pack tops, what people hate.
6. **Their visuals.** What the first store screenshot hooks with, the icon grid of the top 20, level of art detail in play. This sets the **minimum art bar**. It is not something to copy.

## 1.2 The GO gate: four questions

1. **Audience.** Total rating count of exact-genre games across the top 10 for your measured keywords: 5,000 or more (US).
2. **Money.** The genre has games that earn (premium, unlock, packs) and are alive.
3. **Feasible.** One person plus AI can reach the art bar from step 6, without copyright or trademark problems. Answer honestly where character art and effects come from. If the genre lives on beautiful characters and you can only build geometric blocks, change style or art source before GO.
4. **Different.** Different from everything else you ship, in mechanic, palette, font and name (store review treats a family of near-identical apps as spam: guideline 4.3).

All four pass: GO, start immediately. Write three reasons why a competitor's player would switch to you, each tied to one line in the COMPLAINTS table. **Never NO-GO because competitors are strong or the genre is crowded.** If nothing anyone types matches your idea, record the risk: your channel becomes video plus store features, not search.

## 1.3 The prototype: fastest path to the core loop

- Build the core loop by the fastest route (web, simulator, or even a headless sim in tests). Block shapes are allowed here and only here.
- A bot plays for many minutes with zero errors, and you record the numbers.
- Native tip: **separate simulation from drawing** from the first day so the simulation runs without graphics in unit tests. One project ran 150 full matches in 230 seconds that way.
- Auto-play ("AI plays for me") is for the website showcase and for bots. It is not a default mode and must not grant full rewards.
- Play your own prototype and record a video or image sequence to judge pacing. Do not wait for someone else.
- For big rule or economy decisions, ask several independent models the same question separately, collect an agree/differ table, and save it under `docs/council/`.

![Prototype to product](../assets/img/racing-3.jpg)

Next: [02. Plan](02-plan.md)
