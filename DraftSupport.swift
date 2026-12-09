import Foundation

struct DraftSnapshot: Equatable {
    let document: UUID
    let selection: String?
    let before: String?
    let after: String?

    var selectedSource: String? {
        guard let selection, !selection.isEmpty else { return nil }
        return selection
    }

    var source: String {
        selectedSource ?? ((before ?? "") + (after ?? ""))
    }

    func canReplace(in current: Self) -> Bool {
        selectedSource != nil && self == current
    }
}

enum DraftTranslationLanguage {
    // Apple's installed-source initializer accepts language-only English and Spanish.
    // Keep script/region information for other languages, e.g. zh-Hant.
    static func normalized(_ identifier: String) -> String {
        let language = Locale.Language(identifier: identifier)
        switch language.languageCode?.identifier {
        case "en": return "en"
        case "es": return "es"
        default: return language.minimalIdentifier
        }
    }
}

enum RewriteQuality {
    static func changed(_ result: String, from original: String) -> Bool {
        comparisonText(result) != comparisonText(original)
    }

    static func fixingObviousContractions(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(^|[.!?]\s+)Ill(?=\s+(?:be|have|try|see|let|get|bring|call|text|send|check|ask)\b)"#,
            with: "$1I'll", options: .regularExpression
        )
    }

    static func preservesNumbers(_ result: String, from original: String) -> Bool {
        func numbers(_ text: String) -> [String] {
            text.split(whereSeparator: { !$0.isNumber }).map(String.init)
        }
        return numbers(result) == numbers(original)
    }

    private static func comparisonText(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
