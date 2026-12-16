import SwiftSyntax
import SwiftSyntaxMacros

/// `@CloudSynchronized`: a marker that only `@SettingsModel` reads. It expands
/// to nothing; the macro records the mark in the property's table entry.
public struct CloudSynchronizedMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        []
    }
}
