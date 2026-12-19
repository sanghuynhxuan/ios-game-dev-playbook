import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passedChecks += 1
        print("PASS: \(label)")
    } else {
        failedChecks += 1
        print("FAIL: \(label)")
    }
}

let linter = StoreMetadataLinter()

func makeCleanSubmission() -> StoreSubmission {
    let enUS = LocaleMetadata(
        locale: "en-US",
        appName: "Cinderblade Tactics",
        subtitle: "Turn-Based Spire Crawler",
        promotionalText: "New Act III frost citadel and two playable elementalists are live now.",
        description: "Lead a three-hero warband through shifting obsidian vaults. Combine runes, position for flanks, and master tactical deck synergies across hand-crafted boss encounters.",
        whatsNew: "Added Act III frost citadel, 18 new relics, improved controller glyph hints, and combat pacing refinements.",
        keywords: "roguelike,rpg,dungeon,strategy,deckbuilder,fantasy,heroes,offline,boss,relics,warband"
    )
    let ja = LocaleMetadata(
        locale: "ja",
        appName: "シンダーブレイド戦術",
        subtitle: "ターン制ダンジョン攻略",
        promotionalText: "新章・氷結の砦と2人の新ヒーローが登場。",
        description: "3人パーティを編成し、変化する黒曜石の迷宮を攻略するタクティカルRPG。ルーンの連携と位置取りが勝敗を分けます。",
        whatsNew: "第3幕の氷結の砦と18種類の新レリックを追加し、操作性を改善しました。",
        keywords: "ローグライク,RPG,戦略,デッキ構築,オフライン,ボス戦,ファンタジー"
    )
    let shots: [ScreenshotSpec] = [
        ScreenshotSpec(filename: "iphone69_01_combat.png", deviceClass: .iPhone69, width: 1320, height: 2868),
        ScreenshotSpec(filename: "iphone69_02_map_land.png", deviceClass: .iPhone69, width: 2796, height: 1290),
        ScreenshotSpec(filename: "ipad13_01_combat.png", deviceClass: .iPad13, width: 2064, height: 2752),
        ScreenshotSpec(filename: "ipad13_02_boss_land.png", deviceClass: .iPad13, width: 2732, height: 2048),
    ]
    return StoreSubmission(
        defaultLocale: "en-US",
        requiredLocales: ["en-US", "ja"],
        localizations: [enUS, ja],
        screenshots: shots,
        requiredScreenshotClasses: [.iPhone69, .iPad13],
        previousShippedBuild: BuildVersion(shortVersion: "1.2.0", buildNumber: "14"),
        candidateBuild: BuildVersion(shortVersion: "1.2.1", buildNumber: "15"),
        isUpdate: true
    )
}

// 1. Clean multi-locale submission passes with 0 errors and 0 warnings
let clean = makeCleanSubmission()
let cleanReport = linter.lint(clean)
check(
    cleanReport.passed && cleanReport.errorCount == 0 && cleanReport.warningCount == 0,
    "clean multi-locale (en-US + ja) submission passes with 0 errors and 0 warnings"
)

// 2. 31-character App Name fails exact 30-char limit, while 30-char passes
var badNameSub = clean
badNameSub.localizations[0].appName = String(repeating: "A", count: 31)
let badNameRep = linter.lint(badNameSub)
var exactNameSub = clean
exactNameSub.localizations[0].appName = String(repeating: "A", count: 30)
let exactNameRep = linter.lint(exactNameSub)
check(
    !badNameRep.passed &&
    badNameRep.findings.contains(where: { $0.code == .fieldExceedsLimit && $0.field == "appName" }) &&
    exactNameRep.passed && exactNameRep.errorCount == 0,
    "31-char appName fails limit check (limit 30), while exact 30-char appName passes"
)

// 3. 101-character Keywords fails exact 100-char limit, while 100-char passes
let exact100Kw = "alpha1,bravo2,charli,delta4,echo55,foxtro,golf77,hotel8,india9,juliet,kilo11,lima12,mike13,novemb,os"
var badKwSub = clean
badKwSub.localizations[0].keywords = exact100Kw + "x"
let badKwRep = linter.lint(badKwSub)
var okKwSub = clean
okKwSub.localizations[0].keywords = exact100Kw
let okKwRep = linter.lint(okKwSub)
check(
    exact100Kw.count == 100 &&
    !badKwRep.passed &&
    badKwRep.findings.contains(where: { $0.code == .fieldExceedsLimit && $0.field == "keywords" }) &&
    okKwRep.passed && okKwRep.errorCount == 0,
    "101-char keywords fails limit check (limit 100), while exact 100-char keywords passes"
)

// 4. Subtitle (>30), Promotional Text (>170), Description (>4000), What's New (>4000) limits enforced
var overAllSub = clean
overAllSub.localizations[0].subtitle = String(repeating: "S", count: 31)
overAllSub.localizations[0].promotionalText = String(repeating: "P", count: 171)
overAllSub.localizations[0].description = String(repeating: "D", count: 4_001)
overAllSub.localizations[0].whatsNew = String(repeating: "W", count: 4_001)
let overAllRep = linter.lint(overAllSub)
let limitFields = Set(overAllRep.findings.filter { $0.code == .fieldExceedsLimit }.map { $0.field })
check(
    limitFields == Set(["subtitle", "promotionalText", "description", "whatsNew"]),
    "subtitle (31), promotionalText (171), description (4001), and whatsNew (4001) all trigger field_exceeds_limit"
)

// 5. Comma-space waste "rpg, dungeon, loot" emits warning with exact saved-char count = 2
var spaceWasteSub = clean
spaceWasteSub.localizations[0].keywords = "rpg, dungeon, loot"
let spaceWasteRep = linter.lint(spaceWasteSub)
let wsFinding = spaceWasteRep.findings.first(where: { $0.code == .keywordWhitespaceWaste })
check(
    spaceWasteRep.passed &&
    wsFinding != nil &&
    wsFinding?.severity == .warning &&
    wsFinding?.savedCharacters == 2,
    "comma-space waste 'rpg, dungeon, loot' emits warning saving exact 2 characters"
)

// 6. Word repeated from Title/Subtitle into Keywords flagged as ASO waste, plus stop-word check
var dupTitleSub = clean
// appName = "Cinderblade Tactics", subtitle = "Turn-Based Spire Crawler"
dupTitleSub.localizations[0].keywords = "tactics,spire,rpg,game,dungeon,rpg"
let dupTitleRep = linter.lint(dupTitleSub)
let titleDups = dupTitleRep.findings.filter { $0.code == .keywordDuplicatesTitleOrSubtitle }
let stopFinds = dupTitleRep.findings.filter { $0.code == .keywordStopWord }
let listDups = dupTitleRep.findings.filter { $0.code == .keywordDuplicateWithinList }
check(
    titleDups.count == 2 &&
    stopFinds.count == 1 &&
    listDups.count == 1 &&
    dupTitleRep.totalRecoverableKeywordChars == (8 + 6 + 5 + 4),
    "ASO audit flags title/subtitle repeats ('tactics','spire'), stop-word ('game'), and internal duplicate ('rpg') saving \(dupTitleRep.totalRecoverableKeywordChars) chars"
)

// 7. Competitor platform mention ("Android" / "Google Play") flagged as review risk error
var compSub = clean
compSub.localizations[0].description += " Now with cross-save from Android and Google Play!"
let compRep = linter.lint(compSub)
let compFindings = compRep.findings.filter { $0.code == .reviewRiskCompetitorPlatform }
check(
    !compRep.passed && compFindings.count == 2,
    "competitor mentions ('Android', 'Google Play') trigger 2 review_risk_competitor_platform errors"
)

// 8. Placeholder / pre-release strings ("beta", "TODO") flagged, while "greatest"/"contest" do not false-positive
var placeholderSub = clean
placeholderSub.localizations[0].whatsNew = "TODO: finalize beta patch notes before launch."
let placeholderRep = linter.lint(placeholderSub)
var safeWordSub = clean
safeWordSub.localizations[0].description = "Enter the greatest arena contest and master alphabet runes."
let safeWordRep = linter.lint(safeWordSub)
check(
    !placeholderRep.passed &&
    placeholderRep.findings.filter({ $0.code == .reviewRiskPlaceholderText }).count == 2 &&
    safeWordRep.passed && safeWordRep.errorCount == 0 && safeWordRep.warningCount == 0,
    "placeholder terms ('TODO', 'beta') flagged as errors while 'greatest'/'contest'/'alphabet' produce 0 false positives"
)

// 9. Hardcoded raw price ("$2.99") flagged as localization/pricing warning
var priceSub = clean
priceSub.localizations[0].promotionalText = "Unlock the Shadow Expansion pack for only $2.99 this weekend."
let priceRep = linter.lint(priceSub)
check(
    priceRep.passed &&
    priceRep.warningCount == 1 &&
    priceRep.findings.contains(where: { $0.code == .reviewRiskHardcodedPrice && $0.field == "promotionalText" }),
    "hardcoded price '$2.99' emits review_risk_hardcoded_price warning"
)

// 10. Screenshot matrix: valid iPhone 6.9" + iPad 13" pass, 1080x1920 fails, missing required iPad 13" fails
var badShotSub = clean
badShotSub.screenshots = [
    ScreenshotSpec(filename: "iphone_wrong.png", deviceClass: .iPhone69, width: 1080, height: 1920),
]
let badShotRep = linter.lint(badShotSub)
check(
    !badShotRep.passed &&
    badShotRep.findings.contains(where: { $0.code == .screenshotInvalidDimensions }) &&
    badShotRep.findings.filter({ $0.code == .screenshotMissingRequiredClass }).count == 2,
    "screenshot matrix rejects 1080x1920 on iPhone 6.9\" and flags missing required iPhone 6.9\" + iPad 13\" slots"
)

// 11. Version monotonicity: 1.2.0 (14) -> 1.2.1 (15) & 1.2.0 (15) pass; 1.2.1 (14), 1.2.1 (13), 1.1.9 (15) fail
var sameTrainBump = clean
sameTrainBump.candidateBuild = BuildVersion(shortVersion: "1.2.0", buildNumber: "15")
var sameBuildNum = clean
sameBuildNum.candidateBuild = BuildVersion(shortVersion: "1.2.1", buildNumber: "14")
var lowerBuildNum = clean
lowerBuildNum.candidateBuild = BuildVersion(shortVersion: "1.2.1", buildNumber: "13")
var regressedShort = clean
regressedShort.candidateBuild = BuildVersion(shortVersion: "1.1.9", buildNumber: "15")

let rTrain = linter.lint(sameTrainBump)
let rSameB = linter.lint(sameBuildNum)
let rLowB = linter.lint(lowerBuildNum)
let rRegS = linter.lint(regressedShort)
check(
    cleanReport.passed &&
    rTrain.passed &&
    !rSameB.passed && rSameB.findings.contains(where: { $0.code == .versionBuildNumberNotIncremented }) &&
    !rLowB.passed && rLowB.findings.contains(where: { $0.code == .versionBuildNumberNotIncremented }) &&
    !rRegS.passed && rRegS.findings.contains(where: { $0.code == .versionShortVersionRegressed }),
    "version monotonicity passes 1.2.0(14)->1.2.1(15) & 1.2.0(15), rejects 1.2.1(14), 1.2.1(13), and 1.1.9(15)"
)

// 12. Missing required locale caught, deterministic output, and 1,000-submission throughput benchmark
var missingLocaleSub = clean
missingLocaleSub.requiredLocales = ["en-US", "ja", "de-DE"]
let missingLocRepA = linter.lint(missingLocaleSub)
let missingLocRepB = linter.lint(missingLocaleSub)

let benchStart = DispatchTime.now().uptimeNanoseconds
var totalFindings = 0
for _ in 0..<1_000 {
    totalFindings += linter.lint(dupTitleSub).findings.count
}
let benchEnd = DispatchTime.now().uptimeNanoseconds
let elapsedMs = Double(benchEnd - benchStart) / 1_000_000.0
let lintsPerSec = 1_000.0 / max(1e-6, elapsedMs / 1000.0)

check(
    !missingLocRepA.passed &&
    missingLocRepA == missingLocRepB &&
    missingLocRepA.findings.contains(where: { $0.code == .missingRequiredLocale && $0.locale == "de-DE" }) &&
    totalFindings == 1_000 * dupTitleRep.findings.count &&
    elapsedMs < 5_000.0,
    "missing locale 'de-DE' caught, deterministic report verified, 1,000 full lint passes in \(String(format: "%.2f", elapsedMs)) ms (~\(Int(lintsPerSec)) lints/s)"
)

if failedChecks > 0 {
    print("\(passedChecks) passed, \(failedChecks) failed")
    exit(1)
}
print("Summary: \(passedChecks)/\(passedChecks) checks passed")
print("all checks PASS")
