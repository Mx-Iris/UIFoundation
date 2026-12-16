import SwiftDiagnostics

/// The diagnostics `@SettingsModel` reports on the declaration it is attached to.
enum SettingsModelDiagnostic: DiagnosticMessage {
    case notAClass
    case notFinal
    case nothingToPersist
    /// The macro does not mirror `#if` clauses, so a stored `var` inside one
    /// is neither observed nor in the table.
    case storedPropertyInsideIfConfig(name: String)

    var message: String {
        switch self {
        case .notAClass:
            "@SettingsModel can only be applied to a class"
        case .notFinal:
            "@SettingsModel requires a final class"
        case .nothingToPersist:
            "@SettingsModel found no stored 'var' to persist"
        case .storedPropertyInsideIfConfig(let name):
            "@SettingsModel does not persist '\(name)' declared inside '#if'; move it out of the '#if' or mark it @PersistenceIgnored"
        }
    }

    var diagnosticID: MessageID {
        let identifier = switch self {
        case .notAClass: "notAClass"
        case .notFinal: "notFinal"
        case .nothingToPersist: "nothingToPersist"
        case .storedPropertyInsideIfConfig: "storedPropertyInsideIfConfig"
        }
        return MessageID(domain: "UIFoundationSettingsMacros", id: identifier)
    }

    var severity: DiagnosticSeverity {
        switch self {
        case .notAClass, .notFinal:
            .error
        case .nothingToPersist, .storedPropertyInsideIfConfig:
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
