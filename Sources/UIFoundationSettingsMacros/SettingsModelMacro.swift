import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@SettingsModel`: generates `accessPersistedValues()` and
/// `persistedProperties` from a final class's stored `var`s, and adds the
/// `SettingsModel` conformance when the class does not have it yet.
public struct SettingsModelMacro {}

// MARK: - Member role

extension SettingsModelMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let classDeclaration = declaration.as(ClassDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: SettingsModelDiagnostic.notAClass))
            return []
        }

        let propertyNames = collectPersistedPropertyNames(in: classDeclaration)
        for identifierPattern in collectStoredPropertiesInsideIfConfig(in: classDeclaration) {
            context.diagnose(
                Diagnostic(
                    node: identifierPattern,
                    message: SettingsModelDiagnostic.storedPropertyInsideIfConfig(
                        name: unescapedName(identifierPattern.identifier.trimmed.text)
                    )
                )
            )
        }
        let memberAccessModifier = generatedMemberAccessModifier(for: classDeclaration)
        let observationList = makeAccessPersistedValues(
            propertyNames: propertyNames,
            accessModifier: memberAccessModifier
        )

        guard isFinal(classDeclaration) else {
            context.diagnose(
                Diagnostic(
                    node: classDeclaration.classKeyword,
                    message: SettingsModelDiagnostic.notFinal,
                    fixIt: FixIt(
                        message: SettingsModelFixIt.insertFinal,
                        changes: [
                            .replace(
                                oldNode: Syntax(classDeclaration),
                                newNode: Syntax(addingFinal(to: classDeclaration))
                            ),
                        ]
                    )
                )
            )
            // The table's `[PersistedProperty<Self>]` cannot be met by a non-final
            // class; leaving it to the protocol's default keeps the macro's error
            // the only one the user reads.
            return [observationList]
        }

        if propertyNames.isEmpty {
            context.diagnose(Diagnostic(node: node, message: SettingsModelDiagnostic.nothingToPersist))
        }

        return [
            observationList,
            makePersistedProperties(
                propertyNames: propertyNames,
                className: classDeclaration.name.trimmed.text,
                accessModifier: memberAccessModifier
            ),
        ]
    }
}

// MARK: - Extension role

extension SettingsModelMacro: ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        // The member role reports a misuse; adding a conformance on top would
        // only bury that error under follow-on ones.
        guard !protocols.isEmpty,
              let classDeclaration = declaration.as(ClassDeclSyntax.self),
              isFinal(classDeclaration)
        else {
            return []
        }

        let availabilityAttributes = classDeclaration.attributes.filter { element in
            guard case .attribute(let attribute) = element else { return false }
            return attribute.attributeName.trimmedDescription == "available"
        }
        let inheritedTypes = protocols.map(\.trimmedDescription).joined(separator: ", ")
        var extensionDeclaration = try ExtensionDeclSyntax("extension \(type.trimmed): \(raw: inheritedTypes) {}")
        if !availabilityAttributes.isEmpty {
            extensionDeclaration.attributes = AttributeListSyntax(
                availabilityAttributes.map { $0.trimmed.with(\.trailingTrivia, .newline) }
            )
        }
        return [extensionDeclaration]
    }
}

// MARK: - Collecting properties

extension SettingsModelMacro {
    /// The names of the instance stored `var`s declared directly in the class
    /// body, in declaration order, minus those carrying one of
    /// ``excludingAttributeNames``. Properties with `willSet` / `didSet` count.
    /// Members inside `#if` are not mirrored; see
    /// ``collectStoredPropertiesInsideIfConfig(in:)``.
    static func collectPersistedPropertyNames(in classDeclaration: ClassDeclSyntax) -> [String] {
        classDeclaration.memberBlock.members.flatMap { member -> [String] in
            guard let variableDeclaration = member.decl.as(VariableDeclSyntax.self) else {
                return []
            }
            return persistedIdentifiers(of: variableDeclaration).map { $0.identifier.trimmed.text }
        }
    }

    /// The identifiers of the stored `var`s, by the same rules as the top
    /// level, declared in any `#if` clause of the class body, nested ones
    /// included. The macro leaves them out, and says so on each of them.
    static func collectStoredPropertiesInsideIfConfig(in classDeclaration: ClassDeclSyntax) -> [IdentifierPatternSyntax] {
        classDeclaration.memberBlock.members.flatMap { member -> [IdentifierPatternSyntax] in
            guard let ifConfigDeclaration = member.decl.as(IfConfigDeclSyntax.self) else {
                return []
            }
            return storedProperties(inside: ifConfigDeclaration)
        }
    }

    private static func storedProperties(inside ifConfigDeclaration: IfConfigDeclSyntax) -> [IdentifierPatternSyntax] {
        ifConfigDeclaration.clauses.flatMap { clause -> [IdentifierPatternSyntax] in
            guard case .decls(let members) = clause.elements else {
                return []
            }
            return members.flatMap { member -> [IdentifierPatternSyntax] in
                if let variableDeclaration = member.decl.as(VariableDeclSyntax.self) {
                    return persistedIdentifiers(of: variableDeclaration)
                }
                if let nestedIfConfigDeclaration = member.decl.as(IfConfigDeclSyntax.self) {
                    return storedProperties(inside: nestedIfConfigDeclaration)
                }
                return []
            }
        }
    }

    /// The attributes, by their last name component, that keep a property out:
    /// `ObservationIgnored` (Observation cannot see it), `PersistenceIgnored`,
    /// and MetaCodable's `IgnoreCoding` / `IgnoreEncoding`, which keep it out of
    /// the file. `IgnoreDecoding` is not here: the value is still encoded.
    static let excludingAttributeNames: Set<String> = [
        "ObservationIgnored",
        "PersistenceIgnored",
        "IgnoreCoding",
        "IgnoreEncoding",
    ]

    /// The bindings of one declaration that the macro persists: instance
    /// stored `var`s with a plain identifier, carrying none of
    /// ``excludingAttributeNames``.
    private static func persistedIdentifiers(of variableDeclaration: VariableDeclSyntax) -> [IdentifierPatternSyntax] {
        guard variableDeclaration.bindingSpecifier.tokenKind == .keyword(.var) else {
            return []
        }
        let isTypeProperty = variableDeclaration.modifiers.contains { modifier in
            modifier.name.tokenKind == .keyword(.static) || modifier.name.tokenKind == .keyword(.class)
        }
        if isTypeProperty {
            return []
        }
        let isExcluded = variableDeclaration.attributes.contains { element in
            guard case .attribute(let attribute) = element else { return false }
            return excludingAttributeNames.contains(lastNameComponent(of: attribute.attributeName))
        }
        if isExcluded {
            return []
        }
        return variableDeclaration.bindings.compactMap { binding in
            guard let identifierPattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  isStored(binding)
            else {
                return nil
            }
            return identifierPattern
        }
    }

    /// A binding without accessors, or with only `willSet` / `didSet`, is stored.
    private static func isStored(_ binding: PatternBindingSyntax) -> Bool {
        guard let accessorBlock = binding.accessorBlock else {
            return true
        }
        switch accessorBlock.accessors {
        case .getter:
            return false
        case .accessors(let accessors):
            return !accessors.isEmpty && accessors.allSatisfy { accessor in
                accessor.accessorSpecifier.tokenKind == .keyword(.willSet)
                    || accessor.accessorSpecifier.tokenKind == .keyword(.didSet)
            }
        }
    }

    /// `ObservationIgnored` for both `@ObservationIgnored` and
    /// `@Observation.ObservationIgnored`.
    private static func lastNameComponent(of attributeName: TypeSyntax) -> String {
        if let memberType = attributeName.as(MemberTypeSyntax.self) {
            return memberType.name.text
        }
        if let identifierType = attributeName.as(IdentifierTypeSyntax.self) {
            return identifierType.name.text
        }
        return attributeName.trimmedDescription
    }
}

// MARK: - Generating members

extension SettingsModelMacro {
    private static func makeAccessPersistedValues(propertyNames: [String], accessModifier: String) -> DeclSyntax {
        let reads = propertyNames.map { "    _ = \($0)\n" }.joined()
        return "@MainActor \(raw: accessModifier)func accessPersistedValues() {\n\(raw: reads)}"
    }

    private static func makePersistedProperties(
        propertyNames: [String],
        className: String,
        accessModifier: String
    ) -> DeclSyntax {
        let tableType = "[UIFoundationSettings.PersistedProperty<\(className)>]"
        let table: String
        if propertyNames.isEmpty {
            table = "[]"
        } else {
            let entries = propertyNames.map { propertyName in
                "        UIFoundationSettings.PersistedProperty(\\\(className).\(propertyName), name: \"\(unescapedName(propertyName))\"),\n"
            }
            table = "[\n\(entries.joined())    ]"
        }
        return "@MainActor \(raw: accessModifier)static var persistedProperties: \(raw: tableType) {\n    \(raw: table)\n}"
    }

    /// The name as a string: `` `default` `` is stored under `default`.
    private static func unescapedName(_ propertyName: String) -> String {
        guard propertyName.count >= 2, propertyName.hasPrefix("`"), propertyName.hasSuffix("`") else {
            return propertyName
        }
        return String(propertyName.dropFirst().dropLast())
    }

    /// `SettingsModel` may be public, so the members witnessing its requirements
    /// follow the class: `public` (also for `open`), `package`, or nothing.
    private static func generatedMemberAccessModifier(for classDeclaration: ClassDeclSyntax) -> String {
        for modifier in classDeclaration.modifiers {
            switch modifier.name.tokenKind {
            case .keyword(.public), .keyword(.open):
                return "public "
            case .keyword(.package):
                return "package "
            default:
                continue
            }
        }
        return ""
    }

    private static func isFinal(_ classDeclaration: ClassDeclSyntax) -> Bool {
        classDeclaration.modifiers.contains { $0.name.tokenKind == .keyword(.final) }
    }

    /// The class with `final` after its other modifiers. The `class` keyword's
    /// leading trivia (the line break after the attributes) moves to the first
    /// token that now precedes it.
    private static func addingFinal(to classDeclaration: ClassDeclSyntax) -> ClassDeclSyntax {
        var modifiers = classDeclaration.modifiers
        let classKeyword = classDeclaration.classKeyword
        if modifiers.isEmpty {
            modifiers.append(
                DeclModifierSyntax(
                    name: .keyword(.final, leadingTrivia: classKeyword.leadingTrivia, trailingTrivia: .space)
                )
            )
            return classDeclaration
                .with(\.modifiers, modifiers)
                .with(\.classKeyword, classKeyword.with(\.leadingTrivia, []))
        }
        modifiers.append(DeclModifierSyntax(name: .keyword(.final, trailingTrivia: .space)))
        return classDeclaration.with(\.modifiers, modifiers)
    }
}
