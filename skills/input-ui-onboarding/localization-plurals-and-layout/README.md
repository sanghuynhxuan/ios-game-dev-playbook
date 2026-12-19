# localization-plurals-and-layout

## What it is

A dependency-free Swift localization toolkit covering three common shipping-game failure modes: Unicode CLDR cardinal plural category selection across six representative locale families (English, French, Vietnamese/CJK, Russian, Polish, Arabic), a printf/Apple format-string placeholder validator that catches type mismatches, missing/extra slots, and unindexed multi-placeholder bugs, and a pseudo-localizer paired with a deterministic HUD width-budget overflow checker.

## When to use / when not

Use this in your game's localization pipeline, unit tests, and debug builds to catch string-format crashes and German/Russian button truncation before sending builds to QA or translators.

Do not treat the built-in proportional glyph width estimator as a replacement for real CoreText / SwiftUI measurement on final localized strings with complex shaping (Arabic ligatures, Thai stacked diacritics, or custom display fonts). Use the estimator for fast headless CI checks and verify final layouts in-engine with pseudo-localized screenshots.

## How it works

1. **CLDR Plural Rules (`pluralCategory`)**:
   - **English / German**: `n == 1 -> .one`, else `.other` (`0` is `.other`).
   - **French**: `n == 0 || n == 1 -> .one`, else `.other`.
   - **Vietnamese / Japanese / Chinese / Korean**: always `.other`.
   - **Russian**: `mod10 == 1 && mod100 != 11 -> .one`; `2..4` (not `12..14`) `-> .few`; `0`, `5..9`, or `11..14 -> .many`.
   - **Arabic**: `0 -> .zero`, `1 -> .one`, `2 -> .two`, `mod100 in 3...10 -> .few`, `mod100 in 11...99 -> .many`, else `.other` (so `100` is `.other` and `103` is `.few`).
2. **Placeholder Validation (`validateTranslation`)**: Scans both source and translated strings for specifiers (`%d`, `%1$d`, `%2$@`, `%.1f`, literal `%%`). Any string with 2 or more unindexed placeholders (like `"%d items in %@"`) raises `.unindexedMultiPlaceholder`, because languages with different word order cannot swap arguments safely without `$` indices. Reordered indexed strings (`"%2$@: %1$d Gold"`) pass cleanly while dropped, extra, or type-mismatched slots fail deterministically.
3. **Pseudo-Localization and Width Budget (`pseudoLocalize`, `checkWidthBudget`)**: Replaces ASCII vowels/consonants with accented lookalikes (leaving `%1$@` placeholders untouched), appends `max(minExtraChars, ceil(visibleLen * expansionRatio))` padding characters, wraps the result in `[...]` brackets so clipped ends are obvious in screenshots, and compares estimated point width against the HUD slot's `maxWidthPt`.

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `expansionRatio` | `0.35` (35%) | GUESS | Models German, Russian, and French text expansion |
| `minExtraChars` | `2` chars | GUESS | Short UI labels ("OK", "Go") often expand >100% |
| `wrapBrackets` | `true` (`[...]`) | GUESS | Makes truncated text and hardcoded strings obvious |
| Sample `"Upgrade Gear"` (14 pt, 110 pt button) | `93.5 pt -> 138.3 pt` | MEASURED | Pseudo `"[Úpgráđé Géár áéöü]"` (`1.58x` chars, `28.3 pt` overflow) |
| Throughput (20,000 validate + Arabic plural ops) | `61.28 ms` (`3.06 us/op`) | MEASURED | Apple Silicon laptop class (`swiftc -O`) |

## Code walk-through

The plural selector implements exact integer modulo rules for all six families with zero `Locale` or ICU runtime dependencies:

```swift
public func pluralCategory(for count: Int, locale: LocaleFamily) -> PluralCategory {
    let n = abs(count)
    let mod10 = n % 10
    let mod100 = n % 100

    switch locale {
    case .english:
        return n == 1 ? .one : .other
    case .french:
        return (n == 0 || n == 1) ? .one : .other
    case .vietnamese:
        return .other
    case .russian:
        if mod10 == 1 && mod100 != 11 { return .one }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
        if mod10 == 0 || (5...9).contains(mod10) || (11...14).contains(mod100) { return .many }
        return .other
    case .polish:
        if n == 1 { return .one }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
        return .many
    case .arabic:
        if n == 0 { return .zero }
        if n == 1 { return .one }
        if n == 2 { return .two }
        if (3...10).contains(mod100) { return .few }
        if (11...99).contains(mod100) { return .many }
        return .other
    }
}
```

Notice how `abs(count)` guards against negative counts (for example `-1 HP`) so modulo operations never produce negative remainders.

## Pitfalls

1. **Shipping unindexed multi-placeholder strings (`"%d %@"`).** When a Japanese or German translator reorders `"Found %d coins in %@"` into `"%@: %d"`, `String(format:)` reads an integer as a pointer and crashes at runtime. Require `%1$d` and `%2$@` whenever a string has two or more arguments.
2. **Assuming every language uses English singular/plural (`n == 1`).** French uses singular for `0`, Russian needs `.one` for `21` and `.few` for `22`, and Arabic requires six distinct forms. Hardcoding `count == 1 ? a : b` breaks grammar across half of global app stores.
3. **Corrupting format tokens during pseudo-localization.** Accented replacement over `"%1$@"` turns `%@` or `%d` into `%đ`, crashing debug builds. Parse and pass through `%...` specifiers verbatim.
4. **Sizing HUD buttons tightly to English copy.** `"Upgrade Gear"` fits comfortably inside a `110 pt` button (`93.5 pt`), yet overflows by `28.3 pt` once expanded to German/Russian length. Always budget 35% to 45% horizontal headroom or allow auto-shrink/multi-line wrapping.
5. **Forgetting escaped literal percent signs (`%%`).** A naive `%` scanner mistakes `"100%%"` for a broken placeholder and blocks valid translations like `"Critical Chance +25%%"`.

## How we test it

Compile and run the 13 checks:

```bash
swiftc -O -swift-version 5 Localization.swift main.swift -o /tmp/t_l10n && /tmp/t_l10n && rm -f /tmp/t_l10n
```

The checks verify: CLDR plural categories for English, French, Vietnamese, Russian, and Arabic (including tricky edge counts `0`, `11`, `14`, `21`, `22`, `99`, `100`, `103`), `formatPlural` selection and `.other` fallback, valid reordered positional placeholders with literal `%%`, detection of type mismatches, missing/extra argument positions, unindexed dual placeholders, pseudo-localization bracket/token preservation and expansion factor, HUD width-budget overflow detection, and deterministic output.

## Try this

1. Add a `.czech` locale family (`1 -> .one`, `2...4 -> .few`, else `.other`, note that `22` is `.other` unlike Russian!) and write a `check(...)` assertion comparing `22` in Russian vs Czech.
2. Extend `parsePlaceholders` to also recognize curly-brace template keys (`{player}`, `{count}`) used by JSON localization pipelines, and verify `pseudoLocalize` leaves them intact.
3. Run `checkWidthBudget` over your game's 10 shortest HUD button strings (such as `"Play"`, `"Shop"`, `"Back"`, `"Claim"`) with `minExtraChars = 4` to see which narrow buttons need wider tap targets.
