#if WIDGETS
import AppIntents
import OSLog
import SleeplessCore
import WidgetKit

private let log = Logger(subsystem: "com.suhelmakkad.sleepless", category: "widgets")

/// Connects the app to its desktop widget and Control Center control: reloads them
/// when the setting changes, and runs their intent.
@MainActor
enum WidgetSupport {
    static func connect(_ controller: StatusController) {
        controller.onSettingChange = { value in
            log.notice("Setting changed to \(String(describing: value)); reloading widgets")
            reload()
        }

        if #available(macOS 27.0, *) {
            SleepIntentBridge.handler = { [weak controller] target in
                log.notice("Intent asked to set sleepDisabled=\(target)")

                guard let controller else {
                    throw SleepIntentError.appUnavailable
                }

                switch await controller.change(sleepDisabled: target) {
                case .applied:
                    return
                case .busy:
                    throw SleepIntentError.busy
                case .cancelled:
                    throw CancellationError()
                case .notApplied:
                    throw SleepIntentError.notApplied
                }
            }
        }

        // The setting may have changed while Sleepless wasn't running, and the
        // controller only reports changes from here on.
        reload()
    }

    private static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.status)

        if #available(macOS 26.0, *) {
            ControlCenter.shared.reloadControls(ofKind: WidgetKinds.control)
        }
    }
}
#endif
