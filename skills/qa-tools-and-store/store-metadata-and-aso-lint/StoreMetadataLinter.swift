import Foundation

// MARK: - Data Models

public enum LintSeverity: Int, Comparable, CustomStringConvertible {
    case error = 0
    case warning = 1
    case info = 2

    public static func < (lhs: LintSeverity, rhs: LintSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String {
        switch self {
        case .error: return "ERROR"
        case .warning: return "WARNING"
        case .info: return "INFO"
        }
    }
}

public enum LintCode: String, Equatable {
    case fieldExceedsLimit = "field_exceeds_limit"
    case requiredFieldEmpty = "required_field_empty"
    case missingRequiredLocale = "missing_required_locale"
    case duplicateLocaleEntry = "duplicate_locale_entry"
    case keywordWhitespaceWaste = "keyword_whitespace_waste"
    case keywordEmptyToken = "keyword_empty_token"
    case keywordDuplicateWithinList = "keyword_duplicate_within_list"
    case keywordDuplicatesTitleOrSubtitle = "keyword_duplicates_title_or_subtitle"
    case keywordStopWord = "keyword_stop_word"
    case reviewRiskCompetitorPlatform = "review_risk_competitor_platform"
    case reviewRiskPlaceholderText = "review_risk_placeholder_text"
    case reviewRiskHardcodedPrice = "review_risk_hardcoded_price"
    case screenshotMissingRequiredClass = "screenshot_missing_required_class"
    case screenshotInvalidDimensions = "screenshot_invalid_dimensions"
    case screenshotTooManyInClass = "screenshot_too_many_in_class"
    case versionInvalidFormat = "version_invalid_format"
    case versionShortVersionRegressed = "version_short_version_regressed"
    case versionBuildNumberNotIncremented = "version_build_number_not_incremented"
}

public struct LintFinding: Equatable {
    public let severity: LintSeverity
    public let code: LintCode
    public let locale: String?
    public let field: String
    public let message: String
    public let savedCharacters: Int

    public init(
        severity: LintSeverity,
        code: LintCode,
        locale: String? = nil,
        field: String,
        message: String,
        savedCharacters: Int = 0
    ) {
        self.severity = severity
        self.code = code
        self.locale = locale
        self.field = field
        self.message = message
        self.savedCharacters = savedCharacters
    }
}

public struct LocaleMetadata: Equatable {
    public var locale: String
    public var appName: String
    public var subtitle: String
    public var promotionalText: String
    public var description: String
    public var whatsNew: String
    public var keywords: String

    public init(
        locale: String,
        appName: String,
        subtitle: String,
        promotionalText: String,
        description: String,
        whatsNew: String,
        keywords: String
    ) {
        self.locale = locale
        self.appName = appName
        self.subtitle = subtitle
        self.promotionalText = promotionalText
        self.description = description
        self.whatsNew = whatsNew
        self.keywords = keywords
    }
}

public struct PixelSize: Hashable, Equatable {
    public let width: Int
    public let height: Int

    public init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }
}

public enum ScreenshotDeviceClass: String, CaseIterable, Hashable {
    case iPhone69 = "iPhone 6.9\""
    case iPhone65 = "iPhone 6.5\""
    case iPad13 = "iPad 13\""

    /// Official App Store Connect portrait and landscape pixel dimensions.
    public var allowedDimensions: Set<PixelSize> {
        switch self {
        case .iPhone69:
            return [
                PixelSize(1320, 2868), PixelSize(2868, 1320),
                PixelSize(1290, 2796), PixelSize(2796, 1290),
            ]
        case .iPhone65:
            return [
                PixelSize(1284, 2778), PixelSize(2778, 1284),
                PixelSize(1242, 2688), PixelSize(2688, 1242),
            ]
        case .iPad13:
            return [
                PixelSize(2064, 2752), PixelSize(2752, 2064),
                PixelSize(2048, 2732), PixelSize(2732, 2048),
            ]
        }
    }
}

public struct ScreenshotSpec: Equatable {
    public let filename: String
    public let deviceClass: ScreenshotDeviceClass
    public let width: Int
    public let height: Int

    public init(filename: String, deviceClass: ScreenshotDeviceClass, width: Int, height: Int) {
        self.filename = filename
        self.deviceClass = deviceClass
        self.width = width
        self.height = height
    }
}

public struct BuildVersion: Equatable {
    public let shortVersion: String // CFBundleShortVersionString (e.g. "1.2.1")
    public let buildNumber: String  // CFBundleVersion (e.g. "15" or "15.1")

    public init(shortVersion: String, buildNumber: String) {
        self.shortVersion = shortVersion
        self.buildNumber = buildNumber
    }
}

public struct StoreSubmission: Equatable {
    public var defaultLocale: String
    public var requiredLocales: [String]
    public var localizations: [LocaleMetadata]
    public var screenshots: [ScreenshotSpec]
    public var requiredScreenshotClasses: [ScreenshotDeviceClass]
    public var previousShippedBuild: BuildVersion?
    public var candidateBuild: BuildVersion
    public var isUpdate: Bool

    public init(
        defaultLocale: String = "en-US",
        requiredLocales: [String] = ["en-US"],
        localizations: [LocaleMetadata],
        screenshots: [ScreenshotSpec],
        requiredScreenshotClasses: [ScreenshotDeviceClass] = [.iPhone69, .iPad13],
        previousShippedBuild: BuildVersion? = nil,
        candidateBuild: BuildVersion,
        isUpdate: Bool = true
    ) {
        self.defaultLocale = defaultLocale
        self.requiredLocales = requiredLocales
        self.localizations = localizations
        self.screenshots = screenshots
        self.requiredScreenshotClasses = requiredScreenshotClasses
        self.previousShippedBuild = previousShippedBuild
        self.candidateBuild = candidateBuild
        self.isUpdate = isUpdate
    }
}

public struct LintReport: Equatable {
    public let findings: [LintFinding]

    public var errorCount: Int {
        findings.reduce(0) { $0 + ($1.severity == .error ? 1 : 0) }
    }

    public var warningCount: Int {
        findings.reduce(0) { $0 + ($1.severity == .warning ? 1 : 0) }
    }

    public var totalRecoverableKeywordChars: Int {
        findings.reduce(0) { $0 + $1.savedCharacters }
    }

    public var passed: Bool { errorCount == 0 }
}

// MARK: - App Store Connect Linter Engine

public struct StoreMetadataLinter {
    public static let maxAppNameChars = 30
    public static let maxSubtitleChars = 30
    public static let maxPromotionalTextChars = 170
    public static let maxDescriptionChars = 4_000
    public static let maxWhatsNewChars = 4_000
    public static let maxKeywordsChars = 100
    public static let maxScreenshotsPerClass = 10

    public static let defaultStopWords: Set<String> = [
        "app", "apps", "game", "games", "free", "best", "top", "new",
        "the", "and", "for", "with", "iphone", "ipad", "ios",
    ]

    public static let competitorPhrases: [String] = [
        "android", "google play", "play store", "windows phone",
        "xbox", "playstation", "nintendo", "steam",
    ]

    public static let placeholderPhrases: [String] = [
        "todo", "tbd", "fixme", "lorem ipsum", "placeholder",
        "beta", "alpha", "test build", "test",
    ]

    private let priceRegex: NSRegularExpression
    private let competitorRegexes: [(phrase: String, regex: NSRegularExpression)]
    private let placeholderRegexes: [(phrase: String, regex: NSRegularExpression)]

    public init() {
        self.priceRegex = try! NSRegularExpression(
            pattern: #"(?:(?:\$|€|£|¥)\s*\d+(?:[.,]\d{1,2})?|\b\d+(?:[.,]\d{1,2})?\s*(?:USD|EUR|GBP|JPY)\b)"#,
            options: [.caseInsensitive]
        )
        self.competitorRegexes = Self.competitorPhrases.map { phrase in
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            let rx = try! NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#, options: [.caseInsensitive])
            return (phrase, rx)
        }
        self.placeholderRegexes = Self.placeholderPhrases.map { phrase in
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            let rx = try! NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#, options: [.caseInsensitive])
            return (phrase, rx)
        }
    }

    public func lint(_ submission: StoreSubmission) -> LintReport {
        var findings: [LintFinding] = []

        validateLocales(submission, into: &findings)
        for meta in submission.localizations {
            validateCharacterLimits(meta, isUpdate: submission.isUpdate, into: &findings)
            auditKeywords(meta, into: &findings)
            auditReviewRisks(meta, into: &findings)
        }
        validateScreenshots(submission, into: &findings)
        validateVersions(
            previous: submission.previousShippedBuild,
            candidate: submission.candidateBuild,
            into: &findings
        )

        // Deterministic sort for stable CI diffs and snapshots
        findings.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
            let lLoc = lhs.locale ?? ""
            let rLoc = rhs.locale ?? ""
            if lLoc != rLoc { return lLoc < rLoc }
            if lhs.field != rhs.field { return lhs.field < rhs.field }
            if lhs.code.rawValue != rhs.code.rawValue { return lhs.code.rawValue < rhs.code.rawValue }
            return lhs.message < rhs.message
        }
        return LintReport(findings: findings)
    }

    // MARK: - Locale Coverage

    private func validateLocales(_ submission: StoreSubmission, into findings: inout [LintFinding]) {
        var seen: Set<String> = []
        for meta in submission.localizations {
            if !seen.insert(meta.locale).inserted {
                findings.append(LintFinding(
                    severity: .error,
                    code: .duplicateLocaleEntry,
                    locale: meta.locale,
                    field: "locale",
                    message: "duplicate localization entry for locale '\(meta.locale)'"
                ))
            }
        }

        var required = submission.requiredLocales
        if !required.contains(submission.defaultLocale) {
            required.insert(submission.defaultLocale, at: 0)
        }
        for req in required {
            if !seen.contains(req) {
                findings.append(LintFinding(
                    severity: .error,
                    code: .missingRequiredLocale,
                    locale: req,
                    field: "locale",
                    message: "missing required locale '\(req)' (default fallback: '\(submission.defaultLocale)')"
                ))
            }
        }
    }

    // MARK: - Character Limits

    private func validateCharacterLimits(
        _ meta: LocaleMetadata,
        isUpdate: Bool,
        into findings: inout [LintFinding]
    ) {
        let checks: [(field: String, value: String, maxLen: Int, required: Bool)] = [
            ("appName", meta.appName, Self.maxAppNameChars, true),
            ("subtitle", meta.subtitle, Self.maxSubtitleChars, false),
            ("promotionalText", meta.promotionalText, Self.maxPromotionalTextChars, false),
            ("description", meta.description, Self.maxDescriptionChars, true),
            ("whatsNew", meta.whatsNew, Self.maxWhatsNewChars, isUpdate),
            ("keywords", meta.keywords, Self.maxKeywordsChars, false),
        ]

        for item in checks {
            let trimmed = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.required && trimmed.isEmpty {
                findings.append(LintFinding(
                    severity: .error,
                    code: .requiredFieldEmpty,
                    locale: meta.locale,
                    field: item.field,
                    message: "\(item.field) is required and cannot be empty"
                ))
            }
            let len = item.value.count
            if len > item.maxLen {
                let over = len - item.maxLen
                findings.append(LintFinding(
                    severity: .error,
                    code: .fieldExceedsLimit,
                    locale: meta.locale,
                    field: item.field,
                    message: "\(item.field) is \(len) chars (limit \(item.maxLen), over by \(over))"
                ))
            }
        }
    }

    // MARK: - ASO Keyword Audit

    private func auditKeywords(_ meta: LocaleMetadata, into findings: inout [LintFinding]) {
        let raw = meta.keywords
        guard !raw.isEmpty else { return }

        // 1. Exact wasted whitespace around commas or at string boundaries
        let wastedSpaces = countKeywordWhitespaceWaste(raw)
        if wastedSpaces > 0 {
            findings.append(LintFinding(
                severity: .warning,
                code: .keywordWhitespaceWaste,
                locale: meta.locale,
                field: "keywords",
                message: "remove \(wastedSpaces) unnecessary space(s) around commas or keyword boundaries (use 'a,b,c' without spaces)",
                savedCharacters: wastedSpaces
            ))
        }

        // 2. Token-level checks: empty tokens, internal duplicates, title/subtitle overlap, stop-words
        let indexedTitleWords = tokenizeWords(meta.appName).union(tokenizeWords(meta.subtitle))
        let rawSegments = raw.split(separator: ",", omittingEmptySubsequences: false)
        var seenKeywords: Set<String> = []
        var flaggedTitleWords: Set<String> = []

        for segment in rawSegments {
            let token = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty {
                findings.append(LintFinding(
                    severity: .warning,
                    code: .keywordEmptyToken,
                    locale: meta.locale,
                    field: "keywords",
                    message: "empty keyword segment from consecutive or trailing comma",
                    savedCharacters: 1
                ))
                continue
            }

            let lowerToken = token.lowercased()
            if !seenKeywords.insert(lowerToken).inserted {
                findings.append(LintFinding(
                    severity: .warning,
                    code: .keywordDuplicateWithinList,
                    locale: meta.locale,
                    field: "keywords",
                    message: "duplicate keyword '\(token)' appears multiple times in keywords list",
                    savedCharacters: token.count + 1
                ))
                continue
            }

            let wordsInToken = tokenizeWords(token)
            for word in wordsInToken.sorted() {
                if indexedTitleWords.contains(word) && flaggedTitleWords.insert(word).inserted {
                    let saved = (wordsInToken.count == 1) ? (token.count + 1) : (word.count + 1)
                    findings.append(LintFinding(
                        severity: .warning,
                        code: .keywordDuplicatesTitleOrSubtitle,
                        locale: meta.locale,
                        field: "keywords",
                        message: "keyword word '\(word)' is already indexed in appName/subtitle and wastes ASO budget",
                        savedCharacters: saved
                    ))
                }
            }

            if Self.defaultStopWords.contains(lowerToken) {
                findings.append(LintFinding(
                    severity: .warning,
                    code: .keywordStopWord,
                    locale: meta.locale,
                    field: "keywords",
                    message: "generic stop-word '\(token)' provides weak ASO value (auto-indexed or ignored)",
                    savedCharacters: token.count + 1
                ))
            }
        }
    }

    /// Counts whitespace characters that are adjacent to commas or leading/trailing in the keywords field.
    /// Spaces *inside* a multi-word phrase (e.g. "tower defense") are preserved; spaces next to commas are wasted.
    public func countKeywordWhitespaceWaste(_ raw: String) -> Int {
        let segments = raw.split(separator: ",", omittingEmptySubsequences: false)
        var wasted = 0
        for seg in segments {
            let trimmed = seg.trimmingCharacters(in: .whitespaces)
            wasted += seg.count - trimmed.count
        }
        return wasted
    }

    private func tokenizeWords(_ text: String) -> Set<String> {
        var words: Set<String> = []
        var current = ""
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.insert(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty {
            words.insert(current)
        }
        return words
    }

    // MARK: - App Review Risk Audit

    private func auditReviewRisks(_ meta: LocaleMetadata, into findings: inout [LintFinding]) {
        let textFields: [(String, String)] = [
            ("appName", meta.appName),
            ("subtitle", meta.subtitle),
            ("promotionalText", meta.promotionalText),
            ("description", meta.description),
            ("whatsNew", meta.whatsNew),
            ("keywords", meta.keywords),
        ]

        for (fieldName, text) in textFields {
            guard !text.isEmpty else { continue }
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)

            for (phrase, rx) in competitorRegexes {
                if rx.firstMatch(in: text, options: [], range: nsRange) != nil {
                    findings.append(LintFinding(
                        severity: .error,
                        code: .reviewRiskCompetitorPlatform,
                        locale: meta.locale,
                        field: fieldName,
                        message: "mentions competitor platform '\(phrase)' (App Review Guideline 2.3.10 risk)"
                    ))
                }
            }

            for (phrase, rx) in placeholderRegexes {
                if rx.firstMatch(in: text, options: [], range: nsRange) != nil {
                    findings.append(LintFinding(
                        severity: .error,
                        code: .reviewRiskPlaceholderText,
                        locale: meta.locale,
                        field: fieldName,
                        message: "contains placeholder or pre-release term '\(phrase)' (App Review Guideline 2.1/2.2 risk)"
                    ))
                }
            }

            let priceMatches = priceRegex.matches(in: text, options: [], range: nsRange)
            if let first = priceMatches.first, let range = Range(first.range, in: text) {
                let sample = String(text[range])
                findings.append(LintFinding(
                    severity: .warning,
                    code: .reviewRiskHardcodedPrice,
                    locale: meta.locale,
                    field: fieldName,
                    message: "contains hardcoded price '\(sample)'; remove raw prices that drift across storefronts and tiers"
                ))
            }
        }
    }

    // MARK: - Screenshot Dimension Matrix

    private func validateScreenshots(_ submission: StoreSubmission, into findings: inout [LintFinding]) {
        var validCountByClass: [ScreenshotDeviceClass: Int] = [:]
        var totalCountByClass: [ScreenshotDeviceClass: Int] = [:]

        for shot in submission.screenshots {
            totalCountByClass[shot.deviceClass, default: 0] += 1
            let size = PixelSize(shot.width, shot.height)
            if shot.deviceClass.allowedDimensions.contains(size) {
                validCountByClass[shot.deviceClass, default: 0] += 1
            } else {
                findings.append(LintFinding(
                    severity: .error,
                    code: .screenshotInvalidDimensions,
                    locale: nil,
                    field: "screenshots.\(shot.deviceClass.rawValue)",
                    message: "'\(shot.filename)' is \(shot.width)x\(shot.height), which is not valid for \(shot.deviceClass.rawValue)"
                ))
            }
        }

        for reqClass in submission.requiredScreenshotClasses {
            let validCount = validCountByClass[reqClass, default: 0]
            if validCount == 0 {
                findings.append(LintFinding(
                    severity: .error,
                    code: .screenshotMissingRequiredClass,
                    locale: nil,
                    field: "screenshots.\(reqClass.rawValue)",
                    message: "missing at least one valid screenshot for required display class \(reqClass.rawValue)"
                ))
            }
        }

        for (deviceClass, count) in totalCountByClass where count > Self.maxScreenshotsPerClass {
            findings.append(LintFinding(
                severity: .error,
                code: .screenshotTooManyInClass,
                locale: nil,
                field: "screenshots.\(deviceClass.rawValue)",
                message: "\(deviceClass.rawValue) has \(count) screenshots (App Store Connect limit is \(Self.maxScreenshotsPerClass))"
            ))
        }
    }

    // MARK: - Version & Build Number Monotonicity

    public static func parseVersionComponents(_ raw: String) -> [Int]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 1 && parts.count <= 3 else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for p in parts {
            guard !p.isEmpty, p.allSatisfy({ $0.isASCII && $0.isNumber }), let val = Int(p) else {
                return nil
            }
            nums.append(val)
        }
        return nums
    }

    public static func compareVersionTuples(_ lhs: [Int], _ rhs: [Int]) -> Int {
        let maxCount = max(lhs.count, rhs.count)
        for i in 0..<maxCount {
            let a = i < lhs.count ? lhs[i] : 0
            let b = i < rhs.count ? rhs[i] : 0
            if a < b { return -1 }
            if a > b { return 1 }
        }
        return 0
    }

    private func validateVersions(
        previous: BuildVersion?,
        candidate: BuildVersion,
        into findings: inout [LintFinding]
    ) {
        let candShort = Self.parseVersionComponents(candidate.shortVersion)
        let candBuild = Self.parseVersionComponents(candidate.buildNumber)

        if candShort == nil {
            findings.append(LintFinding(
                severity: .error,
                code: .versionInvalidFormat,
                locale: nil,
                field: "CFBundleShortVersionString",
                message: "invalid CFBundleShortVersionString '\(candidate.shortVersion)' (expected 1-3 dot-separated integers)"
            ))
        }
        if candBuild == nil {
            findings.append(LintFinding(
                severity: .error,
                code: .versionInvalidFormat,
                locale: nil,
                field: "CFBundleVersion",
                message: "invalid CFBundleVersion '\(candidate.buildNumber)' (expected 1-3 dot-separated integers)"
            ))
        }

        guard let prev = previous else { return }
        guard let prevShort = Self.parseVersionComponents(prev.shortVersion),
              let prevBuild = Self.parseVersionComponents(prev.buildNumber) else {
            findings.append(LintFinding(
                severity: .error,
                code: .versionInvalidFormat,
                locale: nil,
                field: "previousShippedBuild",
                message: "previous shipped build has invalid version format: \(prev.shortVersion) (\(prev.buildNumber))"
            ))
            return
        }

        if let cs = candShort {
            if Self.compareVersionTuples(cs, prevShort) < 0 {
                findings.append(LintFinding(
                    severity: .error,
                    code: .versionShortVersionRegressed,
                    locale: nil,
                    field: "CFBundleShortVersionString",
                    message: "CFBundleShortVersionString regressed from \(prev.shortVersion) to \(candidate.shortVersion)"
                ))
            }
        }

        if let cb = candBuild {
            if Self.compareVersionTuples(cb, prevBuild) <= 0 {
                findings.append(LintFinding(
                    severity: .error,
                    code: .versionBuildNumberNotIncremented,
                    locale: nil,
                    field: "CFBundleVersion",
                    message: "CFBundleVersion must strictly increase from \(prev.buildNumber) (got \(candidate.buildNumber))"
                ))
            }
        }
    }
}
