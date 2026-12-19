# 09. Balance with bots, performance, final QA, after submission

Do this **last**, when features, 3D and art are finished. Balancing a game whose content is still moving wastes the work.

## 9.1 Write `BALANCE.md` before writing any bot

(a) every resource the player controls (money, upgrades, skills, cards, items); (b) every way to lose (including a boss leaking through, time out, out of turns); (c) the genre's margin-of-victory measure (health left, time left, spare moves); (d) numeric targets for each bot below.

## 9.2 The bot suite

A bot is a rule-bound player that must succeed or fail in a **known** way. If a lazy bot wins, the game does not need the player. Targets (percentages are starting guesses, adjust with a written reason):

1. **Lazy bot** (does nothing, or only uses what is given): loses every level. 100 percent. Hard rule.
2. **One-trick bot** (repeats the single strongest option): wins at most 1/3 of levels.
3. **Missing-pillar bot**: one bot per resource in (a) that ignores exactly that resource. From mid game they win at most 1/3. If they still win, rebalance or remove the resource. Hard rule.
4. **Decent bot** (2 or 3 different strategies) on the hardest level of each region: first attempt 25 to 50 percent, after 3 attempts 50 to 80 percent, no strategy 100 percent. If your game has them: the median of (c) in won games at most 40 percent of baseline, no more than a quarter of wins above 70 percent left, unspent money at a win at most 15 percent, every active skill used at least once per level in won runs.
5. **Difficulty curve**: decent-bot win rate rises no more than 10 points from one region to the next.
6. **Every loss condition in (b) has a test that forces exactly that situation.** Hard rule.
7. **Every mode has a bot on the real build** (full UI and mods), at least 10 minutes or the whole mode: zero errors, no hang, also on a real phone. Hard rule.
8. At least 8 seeds per number. **The test FAILS when a match never ends.** Bots must pass every waiting gate themselves (choose card, dialog, result screen).

A tiny runnable version: [samples/balance-bots](../samples/balance-bots). Run it, then loosen the enemy curve in `playWave` and watch the one-trick bot start winning and the suite go red. In the first draft of the sample sim the suite caught a game where a "one-trick" strategy won 86 percent of runs and the decent bot won 99 percent: the game was too easy, and without the suite we would have shipped it.

Real bugs these found:

- Standing still and building nothing won 8 of 60 matches (measured), and the author noticed before the bot did. That is why "lazy bot must lose" exists: only a strong bot cannot tell you whether the game needs a player.
- A bot sat 25 minutes on a relic-choice screen while the test still reported PASS. Hence "bots pass every gate" and "unfinished match fails".
- A shared bot stood at a fixed 13 m from targets, so a short-range flamethrower hero (7 m) never got in range, every run timed out, and all win rates for that hero were wrong. Take the bot's distance from the equipped weapon's range, and when one hero or weapon has an odd timeout rate, plot the bot's position per minute before touching balance.

## 9.3 Performance on a real phone

For **each** graphics tier: average fps, 95th percentile frame time, temperature after 15 minutes, memory. Optimize until the chosen fps holds, then fix the default. Simulator numbers do not count.

## 9.4 Final regression on the release build

- Clean install, upgrade from an old save, cold start with the network off, background and return mid-match, call or Siri interruption.
- Simulator: purchase and restore with the real buttons (StoreKit config), main flows, screenshot every screen, audio check in en, de (long text), ru (Cyrillic) and ja (wide glyphs) for text overflow.
- Real phone on the exact attached build: every screen once, full screen, no status bar, HUD under the Dynamic Island, paywall shows the real price, fps and heat, audio from the speaker for the right events. **Do not press buy.**
- No debug screens or experiment flags left (guideline 2.5.19).
- iPad compatibility and foldable smoke test: open, play a level, no crash.
- Hand-off report: build number, submission id and item count, real-device images, work left after review, and **what you could not verify**.

## 9.5 After submission

- Clean build products (move archives to cold storage, delete build folders and QA videos).
- Rejected: read the guideline, fix, answer.
- Approved: after 14 days read analytics (D1, D7, purchase rate). The next update follows those numbers.
- Read new store reviews weekly, put reported bugs into the next update, draft replies to 1 to 3 star reviews for a human to approve.
- Write new lessons in a notes file with the game name and date.

Back: [08. Website](08-website.md). Next: [10. Lessons](10-lessons.md)
