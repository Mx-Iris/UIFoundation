import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

import UIFoundationSettingsMacros

/// The macros as the compiler sees them for a class that already conforms to
/// `SettingsModel` (it declares `: PersistentSettings`): the extension role is
/// asked for no conformance.
private let macroSpecsForConformingClass: [String: MacroSpec] = [
    "SettingsModel": MacroSpec(type: SettingsModelMacro.self),
    "PersistenceIgnored": MacroSpec(type: PersistenceIgnoredMacro.self),
    "CloudSynchronized": MacroSpec(type: CloudSynchronizedMacro.self),
]

/// The macros as the compiler sees them for a class that does not conform to
/// `SettingsModel` yet: the extension role is asked to add it.
private let macroSpecsForNonConformingClass: [String: MacroSpec] = [
    "SettingsModel": MacroSpec(
        type: SettingsModelMacro.self,
        conformances: [TypeSyntax(IdentifierTypeSyntax(name: .identifier("SettingsModel")))]
    ),
    "PersistenceIgnored": MacroSpec(type: PersistenceIgnoredMacro.self),
    "CloudSynchronized": MacroSpec(type: CloudSynchronizedMacro.self),
]

/// `assertMacroExpansion` with its failures recorded as Swift Testing issues at
/// the location the assertion reports.
private func assertSettingsModelExpansion(
    _ originalSource: String,
    expandedSource: String,
    diagnostics: [DiagnosticSpec] = [],
    macroSpecs: [String: MacroSpec] = macroSpecsForConformingClass,
    applyFixIts: [String]? = nil,
    fixedSource: String? = nil,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    line: UInt = #line,
    column: UInt = #column
) {
    assertMacroExpansion(
        originalSource,
        expandedSource: expandedSource,
        diagnostics: diagnostics,
        macroSpecs: macroSpecs,
        applyFixIts: applyFixIts,
        fixedSource: fixedSource,
        failureHandler: { failure in
            Issue.record(
                Comment(rawValue: failure.message),
                sourceLocation: SourceLocation(
                    fileID: failure.location.fileID,
                    filePath: failure.location.filePath,
                    line: failure.location.line,
                    column: failure.location.column
                )
            )
        },
        fileID: fileID,
        filePath: filePath,
        line: line,
        column: column
    )
}

@Suite
struct SettingsModelMacroTests {
    @Test
    func collectsStoredVarsInDeclarationOrder() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var general = General()
                var appearance = Appearance()
                var shortcuts: [String: String] = [:]
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var general = General()
                var appearance = Appearance()
                var shortcuts: [String: String] = [:]

                @MainActor func accessPersistedValues() {
                    _ = general
                    _ = appearance
                    _ = shortcuts
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                        UIFoundationSettings.PersistedProperty(\Settings.appearance, name: "appearance"),
                        UIFoundationSettings.PersistedProperty(\Settings.shortcuts, name: "shortcuts"),
                    ]
                }
            }
            """#
        )
    }

    /// A table entry's name is the stable identifier later features key on, so a
    /// backticked property keeps its backticks in code and drops them in the name.
    @Test
    func namesABacktickedPropertyWithoutItsBackticks() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var `default` = General()
                var general = General()
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var `default` = General()
                var general = General()

                @MainActor func accessPersistedValues() {
                    _ = `default`
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.`default`, name: "default"),
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#
        )
    }

    @Test
    func includesPropertiesWithObservers() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var general = General() {
                    willSet { print(newValue) }
                }
                var appearance = Appearance() {
                    willSet { print(newValue) }
                    didSet { print(oldValue) }
                }
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var general = General() {
                    willSet { print(newValue) }
                }
                var appearance = Appearance() {
                    willSet { print(newValue) }
                    didSet { print(oldValue) }
                }

                @MainActor func accessPersistedValues() {
                    _ = general
                    _ = appearance
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                        UIFoundationSettings.PersistedProperty(\Settings.appearance, name: "appearance"),
                    ]
                }
            }
            """#
        )
    }

    @Test
    func skipsLetStaticComputedIgnoredAndObservationIgnored() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                let identifier = UUID()
                static var shared = Settings()
                class var defaultTitle: String { "Untitled" }
                var summary: String { title.uppercased() }
                var clampedDepth: Int {
                    get { depth }
                    set { depth = max(0, newValue) }
                }
                @ObservationIgnored var relay: Relay?
                @Observation.ObservationIgnored var secondRelay: Relay?
                @PersistenceIgnored var lastOpenedPage = ""
                @UIFoundationSettings.PersistenceIgnored var lastSearch = ""
                var (left, right) = (0, 0)
                var title = "Untitled"
                var depth = 0
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                let identifier = UUID()
                static var shared = Settings()
                class var defaultTitle: String { "Untitled" }
                var summary: String { title.uppercased() }
                var clampedDepth: Int {
                    get { depth }
                    set { depth = max(0, newValue) }
                }
                @ObservationIgnored var relay: Relay?
                @Observation.ObservationIgnored var secondRelay: Relay?
                var lastOpenedPage = ""
                @UIFoundationSettings.PersistenceIgnored var lastSearch = ""
                var (left, right) = (0, 0)
                var title = "Untitled"
                var depth = 0

                @MainActor func accessPersistedValues() {
                    _ = title
                    _ = depth
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.title, name: "title"),
                        UIFoundationSettings.PersistedProperty(\Settings.depth, name: "depth"),
                    ]
                }
            }
            """#
        )
    }

    @Test
    func expandsMultipleBindingsInOneDeclaration() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var width = 640.0, height = 480.0
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var width = 640.0, height = 480.0

                @MainActor func accessPersistedValues() {
                    _ = width
                    _ = height
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.width, name: "width"),
                        UIFoundationSettings.PersistedProperty(\Settings.height, name: "height"),
                    ]
                }
            }
            """#
        )
    }

    /// `@Observable` is not registered here, so it stays in the output: what
    /// matters is that `@SettingsModel` generates the same members on either
    /// side of it.
    @Test(arguments: [
        "@Observable\n@SettingsModel\nfinal class Settings: PersistentSettings {",
        "@SettingsModel\n@Observable\nfinal class Settings: PersistentSettings {",
    ])
    func expandsTheSameOnEitherSideOfObservable(header: String) {
        assertSettingsModelExpansion(
            header + "\n    var general = General()\n}",
            expandedSource: #"""
            @Observable
            final class Settings: PersistentSettings {
                var general = General()

                @MainActor func accessPersistedValues() {
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#
        )
    }

    @Test
    func addsConformanceOnlyWhenMissing() {
        let source = #"""
            @available(macOS 14.0, *)
            @SettingsModel
            final class Settings {
                var general = General()
            }
            """#
        let classWithMembers = #"""
            @available(macOS 14.0, *)
            final class Settings {
                var general = General()

                @MainActor func accessPersistedValues() {
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#

        assertSettingsModelExpansion(
            source,
            expandedSource: classWithMembers + #"""


            @available(macOS 14.0, *)
            extension Settings: SettingsModel {
            }
            """#,
            macroSpecs: macroSpecsForNonConformingClass
        )

        assertSettingsModelExpansion(
            source,
            expandedSource: classWithMembers,
            macroSpecs: macroSpecsForConformingClass
        )
    }

    /// A public model conforms to a public protocol, so the members that
    /// witness its requirements must be at least as visible as the class.
    @Test(arguments: [
        (classModifier: "public ", memberModifier: "public "),
        (classModifier: "package ", memberModifier: "package "),
        (classModifier: "", memberModifier: ""),
        (classModifier: "fileprivate ", memberModifier: ""),
    ])
    func generatedMembersFollowTheClassAccessLevel(classModifier: String, memberModifier: String) {
        assertSettingsModelExpansion(
            """
            @SettingsModel
            \(classModifier)final class Settings: PersistentSettings {
                var general = General()
            }
            """,
            expandedSource: #"""
            \#(classModifier)final class Settings: PersistentSettings {
                var general = General()

                @MainActor \#(memberModifier)func accessPersistedValues() {
                    _ = general
                }

                @MainActor \#(memberModifier)static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#
        )
    }

    @Test(arguments: ["struct", "enum", "actor"])
    func rejectsNonClass(keyword: String) {
        assertSettingsModelExpansion(
            """
            @SettingsModel
            \(keyword) Settings {
                var general = General()
            }
            """,
            expandedSource: """
            \(keyword) Settings {
                var general = General()
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@SettingsModel can only be applied to a class", line: 1, column: 1),
            ],
            macroSpecs: macroSpecsForNonConformingClass
        )
    }

    /// The table's type is `[PersistedProperty<Self>]`, which a non-final class
    /// cannot satisfy with its own name. Only the observation list is
    /// generated, so the macro's error is the one the user reads.
    @Test(arguments: [
        (classModifier: "", fixedModifier: "final "),
        (classModifier: "public ", fixedModifier: "public final "),
    ])
    func rejectsNonFinalClassWithFixIt(classModifier: String, fixedModifier: String) {
        let accessModifier = classModifier
        assertSettingsModelExpansion(
            """
            @SettingsModel
            \(classModifier)class Settings: PersistentSettings {
                var general = General()
            }
            """,
            expandedSource: """
            \(classModifier)class Settings: PersistentSettings {
                var general = General()

                @MainActor \(accessModifier)func accessPersistedValues() {
                    _ = general
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@SettingsModel requires a final class",
                    line: 2,
                    column: 1 + classModifier.count,
                    fixIts: [FixItSpec(message: "Insert 'final'")]
                ),
            ],
            macroSpecs: macroSpecsForNonConformingClass,
            applyFixIts: ["Insert 'final'"],
            fixedSource: """
            @SettingsModel
            \(fixedModifier)class Settings: PersistentSettings {
                var general = General()
            }
            """
        )
    }

    /// The macro does not mirror `#if` clauses: a stored `var` inside one is
    /// left out of the list and table, and the user is told so on the property.
    /// Properties the macro would skip at the top level get no warning.
    @Test
    func warnsAboutStoredVarsInsideIfConfig() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var general = General()
                #if DEBUG
                var debugOverlay = false
                @PersistenceIgnored var debugCounter = 0
                @ObservationIgnored var debugRelay: Relay?
                static var debugShared = 0
                var debugSummary: String { "" }
                #if os(macOS)
                var macOverlay = false
                #endif
                #endif
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var general = General()
                #if DEBUG
                var debugOverlay = false
                var debugCounter = 0
                @ObservationIgnored var debugRelay: Relay?
                static var debugShared = 0
                var debugSummary: String { "" }
                #if os(macOS)
                var macOverlay = false
                #endif
                #endif

                @MainActor func accessPersistedValues() {
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#,
            diagnostics: [
                DiagnosticSpec(
                    message: "@SettingsModel does not persist 'debugOverlay' declared inside '#if'; move it out of the '#if' or mark it @PersistenceIgnored",
                    line: 5,
                    column: 9,
                    severity: .warning
                ),
                DiagnosticSpec(
                    message: "@SettingsModel does not persist 'macOverlay' declared inside '#if'; move it out of the '#if' or mark it @PersistenceIgnored",
                    line: 11,
                    column: 9,
                    severity: .warning
                ),
            ]
        )
    }

    /// MetaCodable's `@IgnoreCoding` and `@IgnoreEncoding` keep a property out
    /// of the file, so the macro leaves it out too, at the top level and inside
    /// `#if` alike. `@IgnoreDecoding` still encodes the value, so it is persisted.
    @Test
    func skipsPropertiesExcludedFromCoding() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                @IgnoreCoding var relay: Relay?
                @IgnoreEncoding var draft = ""
                @MetaCodable.IgnoreCoding var secondRelay: Relay?
                @IgnoreDecoding var exportedTitle = ""
                var title = "Untitled"
                #if DEBUG
                @IgnoreCoding var debugRelay: Relay?
                #endif
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                @IgnoreCoding var relay: Relay?
                @IgnoreEncoding var draft = ""
                @MetaCodable.IgnoreCoding var secondRelay: Relay?
                @IgnoreDecoding var exportedTitle = ""
                var title = "Untitled"
                #if DEBUG
                @IgnoreCoding var debugRelay: Relay?
                #endif

                @MainActor func accessPersistedValues() {
                    _ = exportedTitle
                    _ = title
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.exportedTitle, name: "exportedTitle"),
                        UIFoundationSettings.PersistedProperty(\Settings.title, name: "title"),
                    ]
                }
            }
            """#
        )
    }

    @Test
    func warnsWhenNothingIsPersisted() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                let identifier = UUID()
                @PersistenceIgnored var lastOpenedPage = ""
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                let identifier = UUID()
                var lastOpenedPage = ""

                @MainActor func accessPersistedValues() {
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    []
                }
            }
            """#,
            diagnostics: [
                DiagnosticSpec(
                    message: "@SettingsModel found no stored 'var' to persist",
                    line: 1,
                    column: 1,
                    severity: .warning
                ),
            ]
        )
    }

    // MARK: - @CloudSynchronized

    /// A marked property's table entry says so, whatever form the property takes:
    /// a qualified attribute name, a backticked name, several bindings in one
    /// declaration.
    @Test
    func cloudSynchronizedMarksTheTableEntry() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                @CloudSynchronized var appearance = Appearance()
                @UIFoundationSettings.CloudSynchronized var general = General()
                @CloudSynchronized var `default` = General()
                @CloudSynchronized var left = 0, right = 0
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var appearance = Appearance()
                @UIFoundationSettings.CloudSynchronized var general = General()
                var `default` = General()
                var left = 0, right = 0

                @MainActor func accessPersistedValues() {
                    _ = appearance
                    _ = general
                    _ = `default`
                    _ = left
                    _ = right
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.appearance, name: "appearance", isCloudSynchronized: true),
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general", isCloudSynchronized: true),
                        UIFoundationSettings.PersistedProperty(\Settings.`default`, name: "default", isCloudSynchronized: true),
                        UIFoundationSettings.PersistedProperty(\Settings.left, name: "left", isCloudSynchronized: true),
                        UIFoundationSettings.PersistedProperty(\Settings.right, name: "right", isCloudSynchronized: true),
                    ]
                }
            }
            """#
        )
    }

    /// Only the marker turns synchronization on: an unmarked branch's entry is
    /// written exactly as before, other attributes notwithstanding.
    @Test
    func unmarkedBranchIsNotSynchronized() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                @CloudSynchronized @Default(Appearance.default) var appearance: Appearance = .default
                @Default(WindowState.default) var windowState: WindowState = .default
                var title = "Untitled"
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                @Default(Appearance.default) var appearance: Appearance = .default
                @Default(WindowState.default) var windowState: WindowState = .default
                var title = "Untitled"

                @MainActor func accessPersistedValues() {
                    _ = appearance
                    _ = windowState
                    _ = title
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.appearance, name: "appearance", isCloudSynchronized: true),
                        UIFoundationSettings.PersistedProperty(\Settings.windowState, name: "windowState"),
                        UIFoundationSettings.PersistedProperty(\Settings.title, name: "title"),
                    ]
                }
            }
            """#
        )
    }

    /// A property left out of persistence cannot be synchronized, so asking for
    /// both is an error, in either attribute order and inside `#if` too. The
    /// property stays out of the table.
    @Test(arguments: [
        (attribute: "PersistenceIgnored", keptAttribute: ""),
        (attribute: "ObservationIgnored", keptAttribute: "@ObservationIgnored "),
        (attribute: "IgnoreCoding", keptAttribute: "@IgnoreCoding "),
        (attribute: "IgnoreEncoding", keptAttribute: "@IgnoreEncoding "),
    ])
    func ignoredAndSynchronizedTogetherIsAnError(attribute: String, keptAttribute: String) {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var general = General()
                @CloudSynchronized @\#(attribute) var lastOpenedPage = ""
                #if DEBUG
                @\#(attribute) @CloudSynchronized var debugOverlay = false
                #endif
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var general = General()
                \#(keptAttribute)var lastOpenedPage = ""
                #if DEBUG
                \#(keptAttribute)var debugOverlay = false
                #endif

                @MainActor func accessPersistedValues() {
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#,
            diagnostics: [
                DiagnosticSpec(
                    message: "@SettingsModel cannot synchronize 'lastOpenedPage', which @\(attribute) leaves out of persistence; remove @CloudSynchronized or @\(attribute)",
                    line: 4,
                    column: 5
                ),
                DiagnosticSpec(
                    message: "@SettingsModel cannot synchronize 'debugOverlay', which @\(attribute) leaves out of persistence; remove @CloudSynchronized or @\(attribute)",
                    line: 6,
                    column: 5 + attribute.count + 2
                ),
            ]
        )
    }

    /// The marker changes nothing about `#if`: a marked stored `var` inside one
    /// is still left out, with the same warning.
    @Test
    func synchronizedPropertyInsideIfConfigStillWarns() {
        assertSettingsModelExpansion(
            #"""
            @SettingsModel
            final class Settings: PersistentSettings {
                var general = General()
                #if os(macOS)
                @CloudSynchronized var touchBar = false
                #endif
            }
            """#,
            expandedSource: #"""
            final class Settings: PersistentSettings {
                var general = General()
                #if os(macOS)
                var touchBar = false
                #endif

                @MainActor func accessPersistedValues() {
                    _ = general
                }

                @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
                    [
                        UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
                    ]
                }
            }
            """#,
            diagnostics: [
                DiagnosticSpec(
                    message: "@SettingsModel does not persist 'touchBar' declared inside '#if'; move it out of the '#if' or mark it @PersistenceIgnored",
                    line: 5,
                    column: 28,
                    severity: .warning
                ),
            ]
        )
    }
}
