import AppIntents
import SleeplessCore
import SwiftUI
import WidgetKit

/// The Prevent Sleep toggle for Control Center and the menu bar.
struct SleepControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.control, provider: Provider()) { isOn in
            ControlWidgetToggle("Prevent Sleep", isOn: isOn, action: SetSleepPreventedIntent()) { isOn in
                Label(isOn ? "On" : "Off", systemImage: isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer")
            }
        }
        .displayName("Prevent Sleep")
        .description("Keeps your Mac awake, even with the lid closed.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }

        /// Throws rather than guess when macOS isn't reporting the setting, so the
        /// control never shows Off while sleep might still be prevented.
        func currentValue() async throws -> Bool {
            guard let value = SleepSetting.liveValue() else {
                throw SleepSettingUnavailable()
            }

            return value
        }
    }

    struct SleepSettingUnavailable: Error {}
}
