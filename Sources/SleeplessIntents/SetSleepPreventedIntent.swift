import AppIntents

/// Turns `pmset disablesleep` on or off for the desktop widget and the Control Center
/// control. It isn't listed in Shortcuts or Spotlight, and it only runs while the Mac
/// is unlocked.
///
/// The widget extension is sandboxed and can't run `sudo` or show the administrator
/// dialog, so the intent only ever runs in the Sleepless app, which does the change.
@available(macOS 27.0, *)
struct SetSleepPreventedIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Prevent Sleep"
    static let description = IntentDescription("Keeps your Mac awake, even with the lid closed, or lets it sleep again.")
    static let allowedExecutionTargets: IntentExecutionTargets = .main
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Prevent Sleep")
    var value: Bool

    init() {}

    init(value: Bool) {
        self.value = value
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SleepIntentBridge.change(sleepDisabled: value)
        return .result()
    }
}

/// Connects the intent to whatever applies the change. Only the app sets `handler`.
@MainActor
enum SleepIntentBridge {
    static var handler: ((Bool) async throws -> Void)?

    static func change(sleepDisabled: Bool) async throws {
        // When the system launches the app to run the intent, the intent can arrive
        // while the app is still finishing launching. Give it a moment to connect.
        for _ in 0..<50 where handler == nil {
            try await Task.sleep(for: .milliseconds(100))
        }

        guard let handler else {
            throw SleepIntentError.appUnavailable
        }

        // Don't start a change nobody wants. The app checks again right before it runs
        // a command; once one has run, it waits for macOS to confirm the change.
        try Task.checkCancellation()
        try await handler(sleepDisabled)
    }
}

enum SleepIntentError: Error, CustomLocalizedStringResourceConvertible {
    case appUnavailable
    case busy
    case notApplied

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .appUnavailable:
            "Open Sleepless to change the sleep setting."
        case .busy:
            "Sleepless is already changing the sleep setting."
        case .notApplied:
            "Sleepless couldn’t change the sleep setting."
        }
    }
}
