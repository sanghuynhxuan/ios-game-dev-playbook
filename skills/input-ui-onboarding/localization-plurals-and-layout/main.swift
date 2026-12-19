import Foundation

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(label)\n", stderr)
    }
}

// 1. English plural rules: 0 -> other, 1 -> one, 2 -> other
do {
    let ok = pluralCategory(for: 0, locale: .english) == .other &&
             pluralCategory(for: 1, locale: .english) == .one &&
             pluralCategory(for: 2, locale: .english) == .other &&
             pluralCategory(for: 21, locale: .english) == .other
    check(ok, "English maps 0->other, 1->one, 2->other, 21->other")
}

// 2. French plural rules: 0 and 1 -> one, 2 -> other
do {
    let ok = pluralCategory(for: 0, locale: .french) == .one &&
             pluralCategory(for: 1, locale: .french) == .one &&
             pluralCategory(for: 2, locale: .french) == .other
    check(ok, "French maps 0->one, 1->one, 2->other")
}

// 3. Vietnamese / CJK plural rules: always other
do {
    let samples = [0, 1, 2, 5, 11, 21, 100]
    let allOther = samples.allSatisfy { pluralCategory(for: $0, locale: .vietnamese) == .other }
    check(allOther, "Vietnamese maps every cardinal integer to .other")
}

// 4. Russian Slavic plural rules: 1->one, 2->few, 5->many, 11->many, 21->one, 22->few
do {
    let ok = pluralCategory(for: 1, locale: .russian) == .one &&
             pluralCategory(for: 2, locale: .russian) == .few &&
             pluralCategory(for: 5, locale: .russian) == .many &&
             pluralCategory(for: 11, locale: .russian) == .many &&
             pluralCategory(for: 14, locale: .russian) == .many &&
             pluralCategory(for: 21, locale: .russian) == .one &&
             pluralCategory(for: 22, locale: .russian) == .few &&
             pluralCategory(for: 25, locale: .russian) == .many
    check(ok, "Russian mod10/mod100 rules classify 1/2/5/11/14/21/22/25 accurately")
}

// 5. Arabic 6-form plural rules: 0->zero, 1->one, 2->two, 3->few, 11->many, 100->other
do {
    let ok = pluralCategory(for: 0, locale: .arabic) == .zero &&
             pluralCategory(for: 1, locale: .arabic) == .one &&
             pluralCategory(for: 2, locale: .arabic) == .two &&
             pluralCategory(for: 3, locale: .arabic) == .few &&
             pluralCategory(for: 10, locale: .arabic) == .few &&
             pluralCategory(for: 11, locale: .arabic) == .many &&
             pluralCategory(for: 99, locale: .arabic) == .many &&
             pluralCategory(for: 100, locale: .arabic) == .other &&
             pluralCategory(for: 103, locale: .arabic) == .few
    check(ok, "Arabic 6-category rules classify 0/1/2/3/10/11/99/100/103 accurately")
}

// 6. Plural string formatting picks right form and falls back to .other
do {
    let forms: [PluralCategory: String] = [
        .one: "%1$d gem",
        .other: "%1$d gems"
    ]
    let en1 = formatPlural(count: 1, locale: .english, forms: forms)
    let en0 = formatPlural(count: 0, locale: .english, forms: forms)
    let vi1 = formatPlural(count: 1, locale: .vietnamese, forms: [.other: "%1$d ngoc"])
    check(en1 == "1 gem" && en0 == "0 gems" && vi1 == "1 ngoc",
          "formatPlural selects matching form and applies .other fallback")
}

// 7. Placeholder validator passes valid reordered positional placeholders (%2$@ %1$d)
do {
    let src = "Found %1$d coins in %2$@"
    let tr = "%2$@: %1$d Gold gefunden (100%%)"
    let errs = validateTranslation(source: src, translation: tr)
    check(errs.isEmpty, "valid reordered indexed placeholders and literal %% pass with zero errors")
}

// 8. Placeholder validator catches mismatched placeholder types
do {
    let src = "Deal %1$d damage to %2$@"
    let bad = "Deal %1$@ damage to %2$@"
    let errs = validateTranslation(source: src, translation: bad)
    check(errs.contains(.typeMismatch(position: 1, expected: .int, actual: .string)),
          "validator catches type mismatch between %1$d and %1$@")
}

// 9. Placeholder validator catches dropped and extra placeholders
do {
    let src = "%1$@ earned %2$d XP"
    let dropped = "%1$@ earned XP"
    let extra = "%1$@ earned %2$d XP (%3$.1f%%)"
    let eDropped = validateTranslation(source: src, translation: dropped)
    let eExtra = validateTranslation(source: src, translation: extra)
    check(eDropped.contains(.missingPosition(2)) && eExtra.contains(.extraPosition(3)),
          "validator reports missing position 2 and extra position 3")
}

// 10. Unindexed dual placeholders (%d %@) are flagged to prevent reordering crashes
do {
    let src = "%d items in %@"
    let errs = validateTranslation(source: src, translation: "%d items in %@")
    check(errs.contains(.unindexedMultiPlaceholder(count: 2)),
          "validator flags unindexed multi-placeholder format strings")
}

// 11. Pseudo-localizer expands by expected factor while keeping format tokens intact
do {
    let src = "Equip %1$@ (+%2$d ATK)"
    let pseudo = pseudoLocalize(src, config: PseudoLocaleConfig(expansionRatio: 0.35, minExtraChars: 2, wrapBrackets: true))
    let keepsTokens = pseudo.contains("%1$@") && pseudo.contains("%2$d")
    let wrapped = pseudo.hasPrefix("[") && pseudo.hasSuffix("]")
    let expanded = Double(pseudo.count) >= Double(src.count) * 1.30
    check(keepsTokens && wrapped && expanded,
          "pseudo-localizer wraps brackets, preserves tokens, and expands length (\(src.count) -> \(pseudo.count) chars)")
}

// 12. Width budget checker detects HUD button overflow under 35% expansion
do {
    // 110 pt HUD button fits English "Upgrade Gear" (~92 pt at 14pt) but overflows pseudo-localized text (~130+ pt)
    let tight = checkWidthBudget("Upgrade Gear", fontSizePt: 14.0, maxWidthPt: 110.0)
    let roomy = checkWidthBudget("Upgrade Gear", fontSizePt: 14.0, maxWidthPt: 180.0)
    check(tight.originalWidthPt < 110.0 && !tight.fits && tight.overflowPt > 15.0 && roomy.fits,
          "width budget flags pseudo-locale overflow on 110pt button (orig=\(String(format: "%.1f", tight.originalWidthPt))pt, pseudo=\(String(format: "%.1f", tight.pseudoWidthPt))pt)")
}

// 13. Determinism across repeated localization checks
do {
    let r1 = checkWidthBudget("Claim Daily Reward %1$d", fontSizePt: 15.0, maxWidthPt: 220.0)
    let r2 = checkWidthBudget("Claim Daily Reward %1$d", fontSizePt: 15.0, maxWidthPt: 220.0)
    check(r1 == r2, "pseudo-localization and width budget calculations are deterministic")
}

// Print measured numbers and micro-benchmark for README
do {
    let sample = checkWidthBudget("Upgrade Gear", fontSizePt: 14.0, maxWidthPt: 110.0)
    print(String(format: "sample_budget: orig=\"%@\" (%.1fpt) -> pseudo=\"%@\" (%.1fpt, expansion=%.2fx, overflow=%.1fpt)",
                 sample.original, sample.originalWidthPt, sample.pseudo, sample.pseudoWidthPt,
                 sample.charExpansionRatio, sample.overflowPt))

    let start = ProcessInfo.processInfo.systemUptime
    var totalErrors = 0
    let iterations = 20_000
    for i in 0..<iterations {
        let errs = validateTranslation(source: "Found %1$d coins in %2$@", translation: "%2$@: %1$d Gold")
        totalErrors += errs.count
        _ = pluralCategory(for: i, locale: .arabic)
    }
    let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
    print(String(format: "benchmark: %d validate+plural ops in %.2f ms (errors=%d)", iterations, ms, totalErrors))
}

print("checks: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
print("all checks PASS")
