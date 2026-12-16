import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct UIFoundationSettingsMacrosPlugin: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [
        SettingsModelMacro.self,
        PersistenceIgnoredMacro.self,
        CloudSynchronizedMacro.self,
    ]
}
