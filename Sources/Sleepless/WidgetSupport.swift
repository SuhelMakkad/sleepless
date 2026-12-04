#if WIDGETS
import AppIntents
import OSLog
import SleeplessCore
import WidgetKit

private let log = Logger(subsystem: "com.suhelmakkad.sleepless", category: "widgets")

/// Links the menu bar app to its widget and Control Center control. Only the Xcode
/// build, which embeds the widget extension, compiles this.
@MainActor
enum WidgetSupport {
    static func connect(_ controller: StatusController) {
        controller.onSettingChange = { value in
            log.notice("Setting changed to \(String(describing: value)); reloading widgets")
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.status)

            if #available(macOS 26.0, *) {
                ControlCenter.shared.reloadControls(ofKind: WidgetKinds.control)
            }
        }

        if #available(macOS 27.0, *) {
            SleepIntentBridge.handler = { [weak controller] target in
                log.notice("Intent asked to set sleepDisabled=\(target)")

                guard let controller else {
                    throw SleepIntentError.appUnavailable
                }

                guard await controller.change(sleepDisabled: target) else {
                    throw SleepIntentError.notApplied
                }
            }
        }
    }
}
#endif
