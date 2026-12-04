import AppKit
import SleeplessCore
import SwiftUI

/// The Timer Presets window. It's a grouped form like the panes in System Settings,
/// so changes apply as they're made and there's nothing to save.
@MainActor
enum PresetsWindow {
    private static var window: NSWindow?

    /// Opens the window with `presets`, or brings it forward if it's already open.
    /// `onChange` gets the whole list after every change.
    static func show(_ presets: [TimerDuration], onChange: @escaping ([TimerDuration]) -> Void) {
        let window = self.window ?? PresetsPanel()
        self.window = window

        // Starts from the saved presets each time it opens.
        if !window.isVisible {
            let model = PresetsModel(presets: presets, onChange: onChange)
            let content = NSHostingController(rootView: PresetsView(model: model))
            content.sizingOptions = .preferredContentSize

            window.contentViewController = content
            window.center()
        }

        window.makeKeyAndOrderFront(nil)
    }
}

/// A window that handles the usual editing and closing keys itself, since Sleepless
/// has no menu bar to provide them.
private final class PresetsPanel: NSWindow {
    init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)

        title = "Timer Presets"
        isReleasedWhenClosed = false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }

        let actions: [String: Selector] = [
            "w": #selector(performClose(_:)),
            "x": #selector(NSText.cut(_:)),
            "c": #selector(NSText.copy(_:)),
            "v": #selector(NSText.paste(_:)),
            "a": #selector(NSText.selectAll(_:)),
        ]

        if let key = event.charactersIgnoringModifiers, let action = actions[key] {
            return NSApp.sendAction(action, to: nil, from: self)
        }

        return super.performKeyEquivalent(with: event)
    }

    /// Escape closes the window, as it does a sheet.
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

/// What the window shows. It's an `ObservableObject` rather than `@State`, because
/// the `@State` macro needs Xcode and `make build` only needs the Command Line Tools.
@MainActor
private final class PresetsModel: ObservableObject {
    @Published private(set) var presets: [TimerDuration]
    @Published var hours = "1"
    @Published var minutes = "30"

    private let onChange: ([TimerDuration]) -> Void

    init(presets: [TimerDuration], onChange: @escaping ([TimerDuration]) -> Void) {
        self.presets = presets
        self.onChange = onChange
    }

    /// The duration typed in Add a Preset, if Sleepless can run it.
    var newPreset: TimerDuration? {
        guard let hours = NumberField.value(hours), let minutes = NumberField.value(minutes) else {
            return nil
        }

        return TimerDuration(hours: hours, minutes: minutes)
    }

    /// Why the typed duration can't be added, or `nil` if it can.
    var addProblem: String? {
        guard let newPreset else {
            return "Choose from 1 minute to 24 hours."
        }

        if presets.contains(newPreset) {
            return "\(newPreset.title) is already in the menu."
        }

        if presets.count >= TimerPresets.limit {
            return "The menu holds up to \(TimerPresets.limit). Remove one first."
        }

        return nil
    }

    func addIfPossible() {
        guard addProblem == nil, let newPreset else {
            return
        }

        change(to: (presets + [newPreset]).sorted())
    }

    func remove(_ preset: TimerDuration) {
        change(to: presets.filter { $0 != preset })
    }

    func restoreDefaults() {
        change(to: TimerPresets.defaults)
    }

    private func change(to newPresets: [TimerDuration]) {
        presets = newPresets
        onChange(newPresets)
    }
}

private struct PresetsView: View {
    @ObservedObject var model: PresetsModel

    var body: some View {
        Form {
            Section {
                ForEach(model.presets, id: \.self) { preset in
                    // Not LabeledContent, which would name the button after the row and
                    // have VoiceOver read "30 Minutes, button" instead of "Remove 30 Minutes".
                    HStack {
                        Text(preset.title)

                        Spacer()

                        Button("Remove \(preset.title)", systemImage: "minus.circle.fill") {
                            model.remove(preset)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Remove from the menu")

                        // The menu needs at least one.
                        .disabled(model.presets.count == 1)
                    }
                }
            } header: {
                Text("Keep Awake For")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("The menu lists these shortest first.")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("Restore Defaults", action: model.restoreDefaults)
                        .disabled(model.presets == TimerPresets.defaults)
                }
            }

            Section {
                LabeledContent("Hours") {
                    NumberField(text: $model.hours, range: 0...24, step: 1, onSubmit: model.addIfPossible)
                }

                LabeledContent("Minutes") {
                    NumberField(text: $model.minutes, range: 0...59, step: 5, onSubmit: model.addIfPossible)
                }
            } header: {
                Text("Add a Preset")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.addProblem ?? "")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("Add to Menu", action: model.addIfPossible)
                        .disabled(model.addProblem != nil)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.default, value: model.presets)
    }
}

/// A short number field with a stepper beside it. Typing updates the value as you
/// go, so a button clicked straight after typing sees the new number.
private struct NumberField: View {
    @Binding var text: String

    let range: ClosedRange<Int>
    let step: Int
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            TextField("0", text: $text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
                .onSubmit(onSubmit)

            Stepper("", value: stepperValue, in: range, step: step)
                .labelsHidden()
        }
    }

    private var stepperValue: Binding<Int> {
        Binding {
            Self.value(text).map { min(max($0, range.lowerBound), range.upperBound) } ?? range.lowerBound
        } set: {
            text = String($0)
        }
    }

    /// An empty field counts as zero, so "2 hours" can leave minutes blank.
    static func value(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)

        guard !trimmed.isEmpty else {
            return 0
        }

        guard trimmed.allSatisfy(\.isASCII), let value = Int(trimmed), value >= 0 else {
            return nil
        }

        return value
    }
}
