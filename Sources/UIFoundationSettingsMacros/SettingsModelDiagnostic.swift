import SwiftDiagnostics

/// The diagnostics `@SettingsModel` reports on the declaration it is attached to.
enum SettingsModelDiagnostic: String, DiagnosticMessage {
    case notAClass
    case notFinal
    case nothingToPersist

    var message: String {
        switch self {
        case .notAClass:
            "@SettingsModel can only be applied to a class"
        case .notFinal:
            "@SettingsModel requires a final class"
        case .nothingToPersist:
            "@SettingsModel found no stored 'var' to persist"
        }
    }

    var diagnosticID: MessageID {
        MessageID(domain: "UIFoundationSettingsMacros", id: rawValue)
    }

    var severity: DiagnosticSeverity {
        switch self {
        case .notAClass, .notFinal:
            .error
        case .nothingToPersist:
            .warning
        }
    }
}

/// The fix-its attached to ``SettingsModelDiagnostic``.
enum SettingsModelFixIt: String, FixItMessage {
    case insertFinal

    var message: String {
        switch self {
        case .insertFinal:
            "Insert 'final'"
        }
    }

    var fixItID: MessageID {
        MessageID(domain: "UIFoundationSettingsMacros", id: rawValue)
    }
}
