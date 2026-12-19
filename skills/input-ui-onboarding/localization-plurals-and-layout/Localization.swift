import Foundation

/// CLDR plural categories supported across major mobile game locales.
public enum PluralCategory: String, CaseIterable, Codable, Sendable {
    case zero
    case one
    case two
    case few
    case many
    case other
}

/// Representative locale plural rule families following Unicode CLDR cardinal rules.
public enum LocaleFamily: String, CaseIterable, Codable, Sendable {
    case english     // en, de, es, it, pt: 1 -> one, else other
    case french      // fr: 0 and 1 -> one, else other
    case vietnamese  // vi, ja, zh, ko: always other
    case russian     // ru, uk: Slavic mod10/mod100 rules (one/few/many)
    case polish      // pl: 1 -> one, 2..4 (not 12..14) -> few, else many
    case arabic      // ar: zero, one, two, 3..10 -> few, 11..99 -> many, else other
}

/// Selects the CLDR cardinal plural category for an integer count.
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
        if mod10 == 1 && mod100 != 11 {
            return .one
        }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            return .few
        }
        if mod10 == 0 || (5...9).contains(mod10) || (11...14).contains(mod100) {
            return .many
        }
        return .other
    case .polish:
        if n == 1 {
            return .one
        }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            return .few
        }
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

/// Renders a pluralized string by choosing the locale's plural form with `.other` fallback.
public func formatPlural(
    count: Int,
    locale: LocaleFamily,
    forms: [PluralCategory: String]
) -> String {
    let cat = pluralCategory(for: count, locale: locale)
    let template = forms[cat] ?? forms[.other] ?? "\(count)"
    return template
        .replacingOccurrences(of: "%1$d", with: "\(count)")
        .replacingOccurrences(of: "%d", with: "\(count)")
}

/// Normalized placeholder value types for format-string validation.
public enum PlaceholderType: String, Equatable, Sendable {
    case int
    case uint
    case float
    case string
}

/// Single parsed printf/Apple-style format placeholder (for example `%1$d`, `%2$@`, `%.1f`).
public struct ParsedPlaceholder: Equatable, Sendable {
    public let position: Int
    public let isExplicitlyIndexed: Bool
    public let type: PlaceholderType
    public let raw: String
}

/// Diagnostics reported when validating localized format strings against a source string.
public enum FormatValidationError: Equatable, Sendable {
    case malformedSpecifier(String)
    case unindexedMultiPlaceholder(count: Int)
    case mixedIndexedAndUnindexed
    case missingPosition(Int)
    case extraPosition(Int)
    case typeMismatch(position: Int, expected: PlaceholderType, actual: PlaceholderType)
    case conflictingDuplicatePosition(position: Int)
}

/// Parses printf / Apple localized format specifiers (`%d`, `%1$@`, `%2$.1f`, `%%`).
public func parsePlaceholders(in format: String) -> (placeholders: [ParsedPlaceholder], errors: [FormatValidationError]) {
    var result: [ParsedPlaceholder] = []
    var errors: [FormatValidationError] = []
    let chars = Array(format)
    var i = 0
    var implicitIndex = 1

    while i < chars.count {
        if chars[i] != "%" {
            i += 1
            continue
        }
        let start = i
        i += 1
        if i >= chars.count {
            errors.append(.malformedSpecifier("%"))
            break
        }
        // Escaped literal percent sign
        if chars[i] == "%" {
            i += 1
            continue
        }

        // Optional positional index: digits followed by '$'
        var explicitPosition: Int? = nil
        let digitStart = i
        while i < chars.count && chars[i].isASCII && chars[i].isNumber {
            i += 1
        }
        if i < chars.count && chars[i] == "$" && i > digitStart {
            explicitPosition = Int(String(chars[digitStart..<i]))
            i += 1
        } else {
            // Digits were field width, rewind
            i = digitStart
        }

        // Optional flags (-, +, space, 0, #)
        while i < chars.count && "-+ 0#".contains(chars[i]) {
            i += 1
        }
        // Optional width
        while i < chars.count && chars[i].isASCII && chars[i].isNumber {
            i += 1
        }
        // Optional precision
        if i < chars.count && chars[i] == "." {
            i += 1
            while i < chars.count && chars[i].isASCII && chars[i].isNumber {
                i += 1
            }
        }
        // Optional length modifiers (l, ll, h, z)
        while i < chars.count && "lhz".contains(chars[i]) {
            i += 1
        }

        guard i < chars.count else {
            errors.append(.malformedSpecifier(String(chars[start..<chars.count])))
            break
        }

        let spec = chars[i]
        i += 1
        let raw = String(chars[start..<i])

        let pType: PlaceholderType
        switch spec {
        case "d", "i":
            pType = .int
        case "u", "x", "X":
            pType = .uint
        case "f", "F", "e", "E", "g", "G":
            pType = .float
        case "@", "s":
            pType = .string
        default:
            errors.append(.malformedSpecifier(raw))
            continue
        }

        let pos: Int
        if let exp = explicitPosition, exp >= 1 {
            pos = exp
        } else {
            pos = implicitIndex
            implicitIndex += 1
        }
        result.append(ParsedPlaceholder(
            position: pos,
            isExplicitlyIndexed: explicitPosition != nil,
            type: pType,
            raw: raw
        ))
    }

    let indexedCount = result.filter(\.isExplicitlyIndexed).count
    let unindexedCount = result.count - indexedCount
    if indexedCount > 0 && unindexedCount > 0 {
        errors.append(.mixedIndexedAndUnindexed)
    } else if result.count >= 2 && unindexedCount == result.count {
        errors.append(.unindexedMultiPlaceholder(count: result.count))
    }

    return (result, errors)
}

/// Validates that a translated format string matches the source string's placeholder positions and types.
/// Reordered indexed placeholders (for example `%2$@ %1$d` vs `%1$d %2$@`) pass cleanly.
public func validateTranslation(source: String, translation: String) -> [FormatValidationError] {
    let src = parsePlaceholders(in: source)
    let tr = parsePlaceholders(in: translation)
    var errors = src.errors + tr.errors

    var srcMap: [Int: PlaceholderType] = [:]
    for p in src.placeholders {
        if let prev = srcMap[p.position], prev != p.type {
            errors.append(.conflictingDuplicatePosition(position: p.position))
        } else {
            srcMap[p.position] = p.type
        }
    }

    var trMap: [Int: PlaceholderType] = [:]
    for p in tr.placeholders {
        if let prev = trMap[p.position], prev != p.type {
            errors.append(.conflictingDuplicatePosition(position: p.position))
        } else {
            trMap[p.position] = p.type
        }
    }

    for pos in srcMap.keys.sorted() {
        guard let trType = trMap[pos] else {
            errors.append(.missingPosition(pos))
            continue
        }
        if let srcType = srcMap[pos], srcType != trType {
            errors.append(.typeMismatch(position: pos, expected: srcType, actual: trType))
        }
    }

    for pos in trMap.keys.sorted() where srcMap[pos] == nil {
        errors.append(.extraPosition(pos))
    }

    return errors
}

/// Configuration for pseudo-localization expansion testing.
public struct PseudoLocaleConfig: Sendable {
    public var expansionRatio: Double
    public var minExtraChars: Int
    public var wrapBrackets: Bool

    public init(expansionRatio: Double = 0.35, minExtraChars: Int = 2, wrapBrackets: Bool = true) {
        self.expansionRatio = max(0.0, expansionRatio)
        self.minExtraChars = max(0, minExtraChars)
        self.wrapBrackets = wrapBrackets
    }
}

private let accentMap: [Character: Character] = [
    "a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
    "c": "ç", "n": "ñ", "s": "š", "z": "ž", "d": "đ",
    "A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
    "C": "Ç", "N": "Ñ", "S": "Š", "Z": "Ž", "D": "Đ"
]

private let paddingCycle: [Character] = ["á", "é", "ö", "ü", "ñ", "š"]

/// Transforms an English UI string into accented pseudo-localized text expanded by `expansionRatio`,
/// preserving printf/Apple format placeholders intact and wrapping in `[...]` to reveal clipping.
public func pseudoLocalize(_ text: String, config: PseudoLocaleConfig = PseudoLocaleConfig()) -> String {
    let chars = Array(text)
    var out: [Character] = []
    out.reserveCapacity(chars.count + 16)

    var visibleTextChars = 0
    var i = 0
    while i < chars.count {
        // Preserve format placeholders such as %1$@ or %.2f untouched.
        if chars[i] == "%" {
            let start = i
            i += 1
            if i < chars.count && chars[i] == "%" {
                out.append("%")
                out.append("%")
                i += 1
                visibleTextChars += 1
                continue
            }
            while i < chars.count && !("diuxXfFeEgG@s".contains(chars[i])) {
                i += 1
            }
            if i < chars.count { i += 1 }
            out.append(contentsOf: chars[start..<i])
            continue
        }
        let ch = chars[i]
        out.append(accentMap[ch] ?? ch)
        visibleTextChars += 1
        i += 1
    }

    let extra = max(config.minExtraChars, Int(ceil(Double(visibleTextChars) * config.expansionRatio)))
    if extra > 0 {
        out.append(" ")
        for k in 0..<(extra - 1) {
            out.append(paddingCycle[k % paddingCycle.count])
        }
    }

    let body = String(out)
    return config.wrapBrackets ? "[\(body)]" : body
}

/// Deterministic proportional width estimate (in UI points) for headless HUD overflow checks.
public func estimateTextWidthPt(_ text: String, fontSizePt: Double) -> Double {
    var units = 0.0
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if v >= 0x4E00 && v <= 0x9FFF || v >= 0x3040 && v <= 0x30FF || v >= 0xAC00 && v <= 0xD7AF {
            units += 1.00 // Full-width CJK glyph
        } else {
            let ch = Character(scalar)
            switch ch {
            case " ":
                units += 0.28
            case "i", "l", "I", "t", "f", "j", "1", ".", ",", ":", ";", "!", "|", "[", "]":
                units += 0.34
            case "m", "w", "M", "W", "%", "@":
                units += 0.84
            default:
                units += ch.isUppercase ? 0.68 : 0.56
            }
        }
    }
    return units * fontSizePt
}

/// Result of checking a UI label against its available horizontal width budget under pseudo-localization.
public struct WidthBudgetReport: Equatable, Sendable {
    public let original: String
    public let pseudo: String
    public let originalWidthPt: Double
    public let pseudoWidthPt: Double
    public let budgetPt: Double
    public let overflowPt: Double
    public let fits: Bool
    public let charExpansionRatio: Double
}

public func checkWidthBudget(
    _ sourceText: String,
    fontSizePt: Double,
    maxWidthPt: Double,
    config: PseudoLocaleConfig = PseudoLocaleConfig()
) -> WidthBudgetReport {
    let pseudo = pseudoLocalize(sourceText, config: config)
    let origW = estimateTextWidthPt(sourceText, fontSizePt: fontSizePt)
    let pseudoW = estimateTextWidthPt(pseudo, fontSizePt: fontSizePt)
    let overflow = max(0.0, pseudoW - maxWidthPt)
    let ratio = sourceText.isEmpty ? 1.0 : Double(pseudo.count) / Double(sourceText.count)
    return WidthBudgetReport(
        original: sourceText,
        pseudo: pseudo,
        originalWidthPt: origW,
        pseudoWidthPt: pseudoW,
        budgetPt: maxWidthPt,
        overflowPt: overflow,
        fits: overflow <= 1e-6,
        charExpansionRatio: ratio
    )
}
