import Foundation

/// Runs a shell script as root through the standard macOS authentication dialog.
enum AdministratorScript {
    enum Outcome: Sendable {
        case succeeded
        case cancelled
        case failed(String)
    }

    /// `NSAppleScript` blocks until the dialog is answered and the script finishes.
    /// Apple's guidance is that it may run off the main thread as long as calls are
    /// serialized, so every call goes through this one serial queue.
    private static let queue = DispatchQueue(label: "com.suhelmakkad.sleepless.administrator-script")

    /// A cancelled task runs nothing. The check comes after the hop off the caller's
    /// actor, and nothing suspends between it and queuing the script.
    static func run(_ source: String) async -> Outcome {
        guard !Task.isCancelled else {
            return .cancelled
        }

        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: runBlocking(source))
            }
        }
    }

    private static func runBlocking(_ source: String) -> Outcome {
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
