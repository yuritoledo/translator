import Foundation
import XCTest

@testable import Translator

@MainActor
final class TargetLanguagesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "TargetLanguagesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsToEnglishAndPortugueseWhenEmpty() {
        let store = TargetLanguages(defaults: defaults)

        XCTAssertEqual(store.identifiers, ["en-US", "pt-BR"])
    }

    func testInvalidStoredValuesFallBackToDefaults() {
        defaults.set(["en-US"], forKey: TargetLanguages.defaultsKey)
        let singleEntryStore = TargetLanguages(defaults: defaults)
        XCTAssertEqual(singleEntryStore.identifiers, ["en-US", "pt-BR"])

        defaults.set(["en-US", "en-GB"], forKey: TargetLanguages.defaultsKey)
        let sameBaseStore = TargetLanguages(defaults: defaults)
        XCTAssertEqual(sameBaseStore.identifiers, ["en-US", "pt-BR"])

        defaults.set(["xxx", "yyy"], forKey: TargetLanguages.defaultsKey)
        let garbageIdentifiersStore = TargetLanguages(defaults: defaults)
        XCTAssertEqual(garbageIdentifiersStore.identifiers, ["en-US", "pt-BR"])
    }

    func testBaseLanguageAndScriptMatching() {
        XCTAssertTrue(
            TargetLanguages.matches(
                Locale.Language(identifier: "en"),
                Locale.Language(identifier: "en-US")
            ))
        XCTAssertTrue(
            TargetLanguages.matches(
                Locale.Language(identifier: "en-US"),
                Locale.Language(identifier: "en-GB")
            ))
        XCTAssertTrue(
            TargetLanguages.matches(
                Locale.Language(identifier: "pt"),
                Locale.Language(identifier: "pt-BR")
            ))
        XCTAssertFalse(
            TargetLanguages.matches(
                Locale.Language(identifier: "zh-Hans"),
                Locale.Language(identifier: "zh-Hant")
            ))
        XCTAssertTrue(
            TargetLanguages.matches(
                Locale.Language(identifier: "zh-Hans"),
                Locale.Language(identifier: "zh-CN")
            ))
    }

    func testAddReorderRemoveAndPersistAcrossInstances() {
        let store = TargetLanguages(defaults: defaults)

        XCTAssertTrue(store.add(Locale.Language(identifier: "de-DE")))
        XCTAssertFalse(store.add(Locale.Language(identifier: "de-DE")))
        XCTAssertEqual(store.identifiers, ["en-US", "pt-BR", "de-DE"])

        store.moveUp(at: 2)
        XCTAssertEqual(store.identifiers, ["en-US", "de-DE", "pt-BR"])

        store.moveDown(at: 0)
        XCTAssertEqual(store.identifiers, ["de-DE", "en-US", "pt-BR"])

        XCTAssertTrue(store.canRemove(at: 1))
        XCTAssertTrue(store.remove(at: 1))
        XCTAssertEqual(store.identifiers, ["de-DE", "pt-BR"])

        XCTAssertFalse(store.canRemove(at: 0))
        XCTAssertFalse(store.remove(at: 0))

        let reloadedStore = TargetLanguages(defaults: defaults)
        XCTAssertEqual(reloadedStore.identifiers, ["de-DE", "pt-BR"])
    }

    func testCannotRemoveLastDistinctBaseLanguageEvenWithRegionalVariants() {
        let store = TargetLanguages(defaults: defaults)
        XCTAssertTrue(store.add(Locale.Language(identifier: "en-GB")))
        XCTAssertEqual(store.identifiers, ["en-US", "pt-BR", "en-GB"])

        XCTAssertFalse(store.canRemove(at: 1))
        XCTAssertFalse(store.remove(at: 1))
        XCTAssertTrue(store.canRemove(at: 0))
        XCTAssertTrue(store.canRemove(at: 2))
    }

    func testInitialTargetUsesHighestPriorityNonSourceLanguage() {
        defaults.set(["pt-BR", "en-US", "de-DE"], forKey: TargetLanguages.defaultsKey)
        let store = TargetLanguages(defaults: defaults)

        let germanTarget = store.initialTarget(for: Locale.Language(identifier: "de"))
        XCTAssertEqual(TargetLanguages.identifier(for: germanTarget), "pt-BR")

        let portugueseTarget = store.initialTarget(for: Locale.Language(identifier: "pt"))
        XCTAssertEqual(TargetLanguages.identifier(for: portugueseTarget), "en-US")

        let englishTarget = store.initialTarget(for: Locale.Language(identifier: "en"))
        XCTAssertEqual(TargetLanguages.identifier(for: englishTarget), "pt-BR")
    }

    func testNextTargetCyclesValidTargetsAndWrapsAround() {
        defaults.set(["pt-BR", "en-US", "de-DE"], forKey: TargetLanguages.defaultsKey)
        let store = TargetLanguages(defaults: defaults)
        let germanSource = Locale.Language(identifier: "de")

        let secondTarget = store.nextTarget(
            after: Locale.Language(identifier: "pt-BR"),
            source: germanSource
        )
        XCTAssertEqual(secondTarget.map { TargetLanguages.identifier(for: $0) }, "en-US")

        let wrappedTarget = store.nextTarget(
            after: Locale.Language(identifier: "en-US"),
            source: germanSource
        )
        XCTAssertEqual(wrappedTarget.map { TargetLanguages.identifier(for: $0) }, "pt-BR")
    }

    func testNextTargetReturnsNilWhenOnlyOneValidTargetRemains() {
        let store = TargetLanguages(defaults: defaults)
        let englishSource = Locale.Language(identifier: "en")

        let nextTarget = store.nextTarget(
            after: Locale.Language(identifier: "pt-BR"),
            source: englishSource
        )
        XCTAssertNil(nextTarget)
    }

    func testNextTargetHandlesRemovedHistoricalTargetAndLegacyBaseCodes() {
        defaults.set(["pt-BR", "de-DE"], forKey: TargetLanguages.defaultsKey)
        let store = TargetLanguages(defaults: defaults)
        let frenchSource = Locale.Language(identifier: "fr")

        let fromRemovedTarget = store.nextTarget(
            after: Locale.Language(identifier: "en-US"),
            source: frenchSource
        )
        XCTAssertEqual(fromRemovedTarget.map { TargetLanguages.identifier(for: $0) }, "pt-BR")

        let fromLegacyBaseCode = store.nextTarget(
            after: Locale.Language(identifier: "pt"),
            source: frenchSource
        )
        XCTAssertEqual(fromLegacyBaseCode.map { TargetLanguages.identifier(for: $0) }, "de-DE")

        defaults.set(["en-US", "pt-BR"], forKey: TargetLanguages.defaultsKey)
        let regionalFallbackStore = TargetLanguages(defaults: defaults)
        let fromRemovedRegionalVariant = regionalFallbackStore.nextTarget(
            after: Locale.Language(identifier: "en-GB"),
            source: frenchSource
        )
        XCTAssertEqual(fromRemovedRegionalVariant.map { TargetLanguages.identifier(for: $0) }, "en-US")
    }

    func testNextTargetCyclesBetweenRegionalVariantsWhenMultipleExist() {
        defaults.set(["en-US", "en-GB", "pt-BR"], forKey: TargetLanguages.defaultsKey)
        let store = TargetLanguages(defaults: defaults)
        let portugueseSource = Locale.Language(identifier: "pt")

        let nextAfterUnitedStates = store.nextTarget(
            after: Locale.Language(identifier: "en-US"),
            source: portugueseSource
        )
        XCTAssertEqual(nextAfterUnitedStates.map { TargetLanguages.identifier(for: $0) }, "en-GB")

        let nextAfterUnitedKingdom = store.nextTarget(
            after: Locale.Language(identifier: "en-GB"),
            source: portugueseSource
        )
        XCTAssertEqual(nextAfterUnitedKingdom.map { TargetLanguages.identifier(for: $0) }, "en-US")
    }

    func testAvailableLanguagesToAddExcludesConfiguredAndSortsByDisplayName() {
        let store = TargetLanguages(defaults: defaults)
        let supported = [
            Locale.Language(identifier: "es-ES"),
            Locale.Language(identifier: "en-US"),
            Locale.Language(identifier: "de-DE"),
            Locale.Language(identifier: "pt-BR"),
            Locale.Language(identifier: "de-DE"),
            Locale.Language(identifier: "en-GB"),
        ]

        let addable = store.availableLanguagesToAdd(from: supported, locale: Locale(identifier: "en_US"))
        let addableIdentifiers = addable.map { TargetLanguages.identifier(for: $0) }

        XCTAssertEqual(addableIdentifiers, ["en-GB", "de-DE", "es-ES"])
    }
}
