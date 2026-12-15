import Foundation
import Observation

@MainActor
@Observable
final class TargetLanguages {
    static let shared = TargetLanguages()
    static let defaultsKey = "targetLanguages"
    static let defaultIdentifiers = ["en-US", "pt-BR"]
    static let minimumDistinctLanguages = 2

    private(set) var identifiers: [String]
    private let defaults: UserDefaults

    var languages: [Locale.Language] {
        let resolvedLanguages = identifiers.map { Locale.Language(identifier: $0) }
        return resolvedLanguages
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedIdentifiers = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        let sanitizedIdentifiers = Self.sanitize(storedIdentifiers)

        if Self.hasMinimumDistinctLanguages(sanitizedIdentifiers) {
            identifiers = sanitizedIdentifiers
        } else {
            identifiers = Self.defaultIdentifiers
        }
    }

    static func identifier(for language: Locale.Language) -> String {
        var components: [String] = []
        let minimalComponents = language.minimalIdentifier.split(separator: "-").map(String.init)

        if let languageCode = language.languageCode?.identifier, !languageCode.isEmpty {
            components.append(languageCode)
        }
        if let scriptCode = language.script?.identifier, !scriptCode.isEmpty, minimalComponents.contains(scriptCode) {
            components.append(scriptCode)
        }
        if let regionCode = language.region?.identifier, !regionCode.isEmpty {
            components.append(regionCode)
        }

        if components.isEmpty {
            let fallbackIdentifier = language.minimalIdentifier
            return fallbackIdentifier
        }

        let canonicalIdentifier = components.joined(separator: "-")
        return canonicalIdentifier
    }

    static func baseKey(for language: Locale.Language) -> String {
        let expandedLanguage = Locale.Language(identifier: language.maximalIdentifier)
        let languageCode = (expandedLanguage.languageCode?.identifier ?? language.minimalIdentifier).lowercased()

        if let scriptCode = expandedLanguage.script?.identifier.lowercased(), !scriptCode.isEmpty {
            let scriptedKey = "\(languageCode)-\(scriptCode)"
            return scriptedKey
        }

        return languageCode
    }

    static func matches(_ firstLanguage: Locale.Language, _ secondLanguage: Locale.Language) -> Bool {
        let firstKey = baseKey(for: firstLanguage)
        let secondKey = baseKey(for: secondLanguage)
        let isMatch = firstKey == secondKey
        return isMatch
    }

    static func displayName(for language: Locale.Language, locale: Locale = .current) -> String {
        let canonicalIdentifier = identifier(for: language)
        if let localizedName = locale.localizedString(forIdentifier: canonicalIdentifier) {
            return localizedName
        }

        let minimalIdentifier = language.minimalIdentifier
        if let fallbackName = locale.localizedString(forIdentifier: minimalIdentifier) {
            return fallbackName
        }

        return canonicalIdentifier
    }

    static func hasMinimumDistinctLanguages(_ candidateIdentifiers: [String]) -> Bool {
        let distinctKeys = Set(
            candidateIdentifiers.map { candidateIdentifier in
                let language = Locale.Language(identifier: candidateIdentifier)
                let key = baseKey(for: language)
                return key
            }
        )
        let meetsMinimum = distinctKeys.count >= minimumDistinctLanguages
        return meetsMinimum
    }

    @discardableResult
    func add(_ language: Locale.Language) -> Bool {
        let canonicalIdentifier = Self.identifier(for: language)
        guard !canonicalIdentifier.isEmpty else { return false }
        guard !identifiers.contains(canonicalIdentifier) else { return false }

        identifiers.append(canonicalIdentifier)
        persist()
        return true
    }

    func canRemove(at index: Int) -> Bool {
        guard identifiers.indices.contains(index) else { return false }

        var remainingIdentifiers = identifiers
        remainingIdentifiers.remove(at: index)
        let canSafelyRemove = Self.hasMinimumDistinctLanguages(remainingIdentifiers)
        return canSafelyRemove
    }

    @discardableResult
    func remove(at index: Int) -> Bool {
        guard canRemove(at: index) else { return false }

        identifiers.remove(at: index)
        persist()
        return true
    }

    func moveUp(at index: Int) {
        guard index > 0 && identifiers.indices.contains(index) else { return }

        identifiers.swapAt(index, index - 1)
        persist()
    }

    func moveDown(at index: Int) {
        guard index < identifiers.count - 1 && identifiers.indices.contains(index) else { return }

        identifiers.swapAt(index, index + 1)
        persist()
    }

    func validTargets(for sourceLanguage: Locale.Language) -> [Locale.Language] {
        let filteredTargets = languages.filter { candidateLanguage in
            let isSameLanguage = Self.matches(candidateLanguage, sourceLanguage)
            return !isSameLanguage
        }
        return filteredTargets
    }

    func availableLanguagesToAdd(
        from supportedLanguages: [Locale.Language],
        locale: Locale = .current
    ) -> [Locale.Language] {
        var seenIdentifiers = Set(identifiers)
        var addableLanguages: [Locale.Language] = []

        for supportedLanguage in supportedLanguages {
            let canonicalIdentifier = Self.identifier(for: supportedLanguage)
            guard !canonicalIdentifier.isEmpty else { continue }
            guard seenIdentifiers.insert(canonicalIdentifier).inserted else { continue }
            addableLanguages.append(Locale.Language(identifier: canonicalIdentifier))
        }

        let sortedLanguages = addableLanguages.sorted { firstLanguage, secondLanguage in
            let firstName = Self.displayName(for: firstLanguage, locale: locale)
            let secondName = Self.displayName(for: secondLanguage, locale: locale)
            let isOrderedBefore = firstName.localizedCaseInsensitiveCompare(secondName) == .orderedAscending
            return isOrderedBefore
        }
        return sortedLanguages
    }

    func initialTarget(for sourceLanguage: Locale.Language) -> Locale.Language {
        let validTargetLanguages = validTargets(for: sourceLanguage)
        if let preferredTarget = validTargetLanguages.first {
            return preferredTarget
        }

        let fallbackTarget = Locale.Language(identifier: Self.defaultIdentifiers[0])
        return fallbackTarget
    }

    func nextTarget(after currentTarget: Locale.Language, source sourceLanguage: Locale.Language) -> Locale.Language? {
        let validTargetLanguages = validTargets(for: sourceLanguage)
        guard !validTargetLanguages.isEmpty else { return nil }

        let currentIdentifier = Self.identifier(for: currentTarget)
        var matchedIndex = validTargetLanguages.firstIndex { candidateLanguage in
            let candidateIdentifier = Self.identifier(for: candidateLanguage)
            return candidateIdentifier == currentIdentifier
        }
        if matchedIndex == nil && currentTarget.region == nil {
            matchedIndex = validTargetLanguages.firstIndex { candidateLanguage in
                let isSameLanguage = Self.matches(candidateLanguage, currentTarget)
                return isSameLanguage
            }
        }

        guard let currentIndex = matchedIndex else {
            let firstValidTarget = validTargetLanguages.first
            return firstValidTarget
        }

        guard validTargetLanguages.count >= 2 else { return nil }

        let nextIndex = (currentIndex + 1) % validTargetLanguages.count
        let nextLanguage = validTargetLanguages[nextIndex]
        return nextLanguage
    }

    func displayNames(locale: Locale = .current) -> [String] {
        let resolvedNames = languages.map { language in
            let displayName = Self.displayName(for: language, locale: locale)
            return displayName
        }

        return resolvedNames
    }

    private func persist() {
        defaults.set(identifiers, forKey: Self.defaultsKey)
    }

    private static func sanitize(_ storedIdentifiers: [String]) -> [String] {
        var seenIdentifiers: Set<String> = []
        var uniqueIdentifiers: [String] = []

        for storedIdentifier in storedIdentifiers {
            let trimmedIdentifier = storedIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedIdentifier.isEmpty else { continue }
            let language = Locale.Language(identifier: trimmedIdentifier)
            guard let languageCode = language.languageCode, languageCode.isISOLanguage else { continue }
            let canonicalIdentifier = identifier(for: language)
            guard !canonicalIdentifier.isEmpty else { continue }
            guard seenIdentifiers.insert(canonicalIdentifier).inserted else { continue }
            uniqueIdentifiers.append(canonicalIdentifier)
        }

        return uniqueIdentifiers
    }
}
