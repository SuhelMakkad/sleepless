import Foundation

/// Runs a shell script as root through the standard macOS authentication dialog.
@MainActor
enum AdministratorScript {
    enum Outcome {
        case succeeded
        case cancelled
        case failed(String)
    }

    /// Blocks the main thread while the dialog is up, which is fine: nothing else
    /// in the app can usefully happen until the user answers it.
    static func run(_ source: String) -> Outcome {
        guard let script = NSAppleScript(source: source) else {
            return .failed("The authorization script could not be created.")
        }

        var error: NSDictionary?
        script.executeAndReturnError(&error)

        guard let error else {
            return .succeeded
        }

        if error[NSAppleScript.errorNumber] as? Int == -128 {
            return .cancelled
        }

        let message = error[NSAppleScript.errorMessage] as? String
        return .failed(message ?? "An unknown error occurred.")
    }
}
