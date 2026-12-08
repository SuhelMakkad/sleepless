import AppKit
import SleeplessCore

/// The top row of the menu, laid out like the Wi‑Fi and Bluetooth menus:
/// a bold title with a switch on the right and a one-line status underneath.
@MainActor
final class SleepHeaderView: NSView {
    var onChange: ((Bool) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Prevent Sleep")
    private let detailLabel = NSTextField(labelWithString: "")
    private let toggle = NSSwitch()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 50))

        titleLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleLabel.textColor = .labelColor

        detailLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.maximumNumberOfLines = 1

        toggle.controlSize = .small
        toggle.target = self
        toggle.action = #selector(switchChanged)
        toggle.setAccessibilityLabel("Prevent Sleep")

        let labels = NSStackView(views: [titleLabel, detailLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2

        for view in [labels, toggle] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggle.leadingAnchor.constraint(greaterThanOrEqualTo: labels.trailingAnchor, constant: 12),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// - Parameters:
    ///   - sleepDisabled: the confirmed live setting, or `nil` if unknown.
    ///   - pending: the value being applied, if a change is in flight.
    ///   - isBusy: whether any privileged operation is running.
    ///   - note: what ends prevention, or what last did.
    func update(sleepDisabled: Bool?, pending: Bool?, isBusy: Bool, note: Note) {
        toggle.state = (pending ?? sleepDisabled) == true ? .on : .off
        toggle.isEnabled = !isBusy

        switch (pending, sleepDisabled) {
        case (true?, _):
            detailLabel.stringValue = "Preventing sleep…"
        case (false?, _):
            detailLabel.stringValue = "Allowing sleep…"
        case (nil, true?):
            switch note {
            case .timerEndsAt(let date):
                detailLabel.stringValue = "Stays awake until \(TimerText.deadline(date, now: .now))."
            case .timerEndFailed:
                detailLabel.stringValue = "Timer ended. Sleep is still prevented."
            case .lowBatteryFailed:
                detailLabel.stringValue = "Battery ran low. Sleep is still prevented."
            case .untilBattery(let level):
                detailLabel.stringValue = "Stays awake until the battery reaches \(level)%."
            case .batteryLowAnyway:
                detailLabel.stringValue = "Stays awake, though the battery is low."
            case .none, .batteryRanLow:
                detailLabel.stringValue = "Stays awake, even with the lid closed."
            }
        case (nil, false?):
            detailLabel.stringValue = note == .batteryRanLow ? "Battery ran low. Sleeps normally." : "Sleeps normally."
        case (nil, nil):
            detailLabel.stringValue = "Couldn’t read the current setting."
        }
    }

    /// The line under the title says what ends prevention, or what last did.
    enum Note: Equatable {
        case none
        case timerEndsAt(Date)
        /// The timer ended but couldn't allow sleep without a password.
        case timerEndFailed
        /// On battery power, Sleepless allows sleep once the battery reaches this level.
        case untilBattery(Int)
        /// On battery power and low, but prevention was turned on anyway.
        case batteryLowAnyway
        /// The battery ran low but sleep couldn't be allowed without a password.
        case lowBatteryFailed
        /// Sleepless allowed sleep because the battery ran low.
        case batteryRanLow
    }

    @objc private func switchChanged() {
        onChange?(toggle.state == .on)
    }
}
