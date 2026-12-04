import AppKit
import SleeplessCore

/// The Custom… dialog behind the timer section of the menu.
@MainActor
enum TimerDialogs {
    /// Asks how long to keep the Mac awake. Returns `nil` if cancelled.
    /// - Parameter isReset: whether a timer is already running, which this replaces.
    static func customDuration(initial: TimerDuration, isReset: Bool) -> TimerDuration? {
        let alert = NSAlert()
        alert.messageText = "Custom Timer"
        alert.informativeText = "Keep your Mac awake for up to 24 hours. Sleepless lets it sleep again when the timer ends."

        let startButton = alert.addButton(withTitle: isReset ? "Reset Timer" : "Start Timer")
        alert.addButton(withTitle: "Cancel")

        // Only a duration Sleepless can run enables the button, so there's no error to show.
        let fields = DurationFields(initial: initial) { duration in
            startButton.isEnabled = duration != nil
        }

        alert.accessoryView = fields.view
        alert.window.initialFirstResponder = fields.hoursField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }

        return fields.duration
    }
}

/// An hours field and a minutes field.
@MainActor
private final class DurationFields: NSObject, NSTextFieldDelegate {
    let view: NSView
    let hoursField: NSTextField

    private let minutesField: NSTextField
    private let onChange: (TimerDuration?) -> Void

    init(initial: TimerDuration, onChange: @escaping (TimerDuration?) -> Void) {
        hoursField = Self.numberField(initial.minutes / 60, label: "Hours")
        minutesField = Self.numberField(initial.minutes % 60, label: "Minutes")
        self.onChange = onChange

        let row = NSStackView(views: [hoursField, Self.caption("hours"), minutesField, Self.caption("minutes")])
        row.orientation = .horizontal
        row.spacing = 6
        row.setCustomSpacing(16, after: row.views[1])
        row.frame = NSRect(origin: .zero, size: row.fittingSize)
        view = row

        super.init()

        // The fields hold their delegate weakly; whoever shows them keeps this alive.
        hoursField.delegate = self
        minutesField.delegate = self
    }

    /// The duration typed, or `nil` if it isn't one Sleepless can run.
    var duration: TimerDuration? {
        guard let hours = Self.wholeNumber(hoursField), let minutes = Self.wholeNumber(minutesField) else {
            return nil
        }

        return TimerDuration(hours: hours, minutes: minutes)
    }

    func controlTextDidChange(_ notification: Notification) {
        onChange(duration)
    }

    private static func numberField(_ value: Int, label: String) -> NSTextField {
        let field = NSTextField(string: String(value))

        field.alignment = .right
        field.setAccessibilityLabel(label)
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        return field
    }

    private static func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = .secondaryLabelColor
        return label
    }

    /// An empty field counts as zero, so "2 hours" can leave minutes blank.
    private static func wholeNumber(_ field: NSTextField) -> Int? {
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)

        guard !text.isEmpty else {
            return 0
        }

        guard text.allSatisfy(\.isASCII), let value = Int(text), value >= 0 else {
            return nil
        }

        return value
    }
}
