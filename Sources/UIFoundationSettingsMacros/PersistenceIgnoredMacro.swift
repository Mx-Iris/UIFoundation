import SwiftSyntax
import SwiftSyntaxMacros

/// `@PersistenceIgnored`: a marker that only `@SettingsModel` reads. It expands
/// to nothing; the property it marks stays exactly as written.
public struct PersistenceIgnoredMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        []
    }
}
