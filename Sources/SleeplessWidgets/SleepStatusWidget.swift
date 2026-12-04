import AppIntents
import SleeplessCore
import SwiftUI
import WidgetKit

struct SleepEntry: TimelineEntry {
    let date: Date
    let sleepDisabled: Bool?
}

/// A small desktop and Notification Center widget that shows and toggles the setting.
struct SleepStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.status, provider: Provider()) { entry in
            SleepStatusView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Prevent Sleep")
        .description("Shows whether your Mac can sleep, and keeps it awake with the lid closed.")
        .supportedFamilies([.systemSmall])
    }

    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> SleepEntry {
            SleepEntry(date: .now, sleepDisabled: false)
        }

        func getSnapshot(in context: Context, completion: @escaping (SleepEntry) -> Void) {
            completion(SleepEntry(date: .now, sleepDisabled: SleepSetting.liveValue()))
        }

        func getTimeline(in context: Context, completion: @escaping (Timeline<SleepEntry>) -> Void) {
            let entry = SleepEntry(date: .now, sleepDisabled: SleepSetting.liveValue())
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }
}

struct SleepStatusView: View {
    let entry: SleepEntry

    var body: some View {
        let isOn = entry.sleepDisabled == true

        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                .font(.title2)
                .foregroundStyle(isOn ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))

            Spacer(minLength: 0)

            Toggle(isOn: isOn, intent: SetSleepPreventedIntent(value: !isOn)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prevent Sleep")
                        .font(.headline)

                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(WidgetSwitchStyle())
            .disabled(entry.sleepDisabled == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var status: String {
        switch entry.sleepDisabled {
        case true?:
            "Stays awake"
        case false?:
            "Sleeps normally"
        case nil:
            "Unknown"
        }
    }
}

/// A switch drawn by hand: widgets can't show the system switch style.
struct WidgetSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            configuration.label

            Capsule()
                .fill(configuration.isOn ? AnyShapeStyle(.orange) : AnyShapeStyle(.fill.secondary))
                .frame(width: 38, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .shadow(radius: 1)
                        .padding(2)
                }
        }
        .contentShape(Rectangle())
    }
}
