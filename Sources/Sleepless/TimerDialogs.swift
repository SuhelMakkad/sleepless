import AppKit
import SleeplessCore

/// The two small dialogs behind the timer section of the menu.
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

        let hoursField = numberField(initial.minutes / 60, label: "Hours")
        let minutesField = numberField(initial.minutes % 60, label: "Minutes")

        func duration() -> TimerDuration? {
            guard let hours = wholeNumber(hoursField), let minutes = wholeNumber(minutesField) else {
                return nil
            }

            return TimerDuration(hours: hours, minutes: minutes)
        }

        let row = NSStackView(views: [hoursField, caption("hours"), minutesField, caption("minutes")])
        row.orientation = .horizontal
        row.spacing = 6
        row.setCustomSpacing(16, after: row.views[1])
        row.frame = NSRect(origin: .zero, size: row.fittingSize)

        alert.accessoryView = row
        alert.window.initialFirstResponder = hoursField

        // Only a duration Sleepless can run enables the button, so there's no error to show.
        let observer = ChangeObserver {
            startButton.isEnabled = duration() != nil
        }

        hoursField.delegate = observer
        minutesField.delegate = observer

        // The fields hold their delegate weakly.
        let response = withExtendedLifetime(observer) {
            alert.runModal()
        }

        guard response == .alertFirstButtonReturn else {
            return nil
        }

        return duration()
    }

    /// Lets the user choose the menu's presets, one pop-up per slot. Returns the
    /// new list, or `nil` if cancelled.
    static func editPresets(_ current: [TimerDuration]) -> [TimerDuration]? {
        let alert = NSAlert()
        alert.messageText = "Edit Timer Presets"
        alert.informativeText = "Choose one to five durations for the menu, and None for any slot you don’t need. The menu lists each one once, shortest first."

        let saveButton = alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        // Keeps a saved duration selectable even if the editor no longer offers it.
        let choices = Set(TimerPresets.choices + current).sorted()

        let popUps = (0..<TimerPresets.limit).map { slot in
            let popUp = NSPopUpButton(frame: .zero, pullsDown: false)

            popUp.addItem(withTitle: "None")
            popUp.menu?.addItem(.separator())

            for duration in choices {
                popUp.addItem(withTitle: duration.title)
                popUp.lastItem?.representedObject = duration.minutes
            }

            popUp.setAccessibilityLabel("Preset \(slot + 1)")
            popUp.widthAnchor.constraint(equalToConstant: 200).isActive = true
            return popUp
        }

        func show(_ durations: [TimerDuration]) {
            for (slot, popUp) in popUps.enumerated() {
                let index = slot < durations.count ? popUp.indexOfItem(withRepresentedObject: durations[slot].minutes) : 0
                popUp.selectItem(at: max(index, 0))
            }
        }

        func selection() -> [TimerDuration] {
            popUps.compactMap { ($0.selectedItem?.representedObject as? Int).flatMap(TimerDuration.init(minutes:)) }
        }

        show(current)

        // The menu needs at least one preset.
        let observer = ChangeObserver {
            saveButton.isEnabled = !selection().isEmpty
        }

        for popUp in popUps {
            popUp.target = observer
            popUp.action = #selector(ChangeObserver.changed)
        }

        // Fills in the defaults without closing, so they can be checked before saving.
        let restorer = ChangeObserver {
            show(TimerPresets.defaults)
            observer.changed()
        }

        let restoreButton = NSButton(title: "Restore Defaults", target: restorer, action: #selector(ChangeObserver.changed))
        restoreButton.controlSize = .small

        let column = NSStackView(views: popUps + [restoreButton])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        column.setCustomSpacing(12, after: popUps[popUps.count - 1])
        column.frame = NSRect(origin: .zero, size: column.fittingSize)

        alert.accessoryView = column

        // The pop-ups and the button hold their targets weakly.
        let response = withExtendedLifetime((observer, restorer)) {
            alert.runModal()
        }

        guard response == .alertFirstButtonReturn else {
            return nil
        }

        return TimerPresets.normalized(selection().map(\.minutes))
    }

    // MARK: - Helpers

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

    /// Runs `onChange` when a pop-up's selection or a text field's contents change.
    private final class ChangeObserver: NSObject, NSTextFieldDelegate {
        private let onChange: () -> Void

        init(_ onChange: @escaping () -> Void) {
            self.onChange = onChange
        }

        @objc func changed() {
            onChange()
        }

        func controlTextDidChange(_ notification: Notification) {
            onChange()
        }
    }
}
