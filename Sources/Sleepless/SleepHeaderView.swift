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
    ///   - timer: the timer that allows sleep again, if any.
    func update(sleepDisabled: Bool?, pending: Bool?, isBusy: Bool, timer: TimerStatus) {
        toggle.state = (pending ?? sleepDisabled) == true ? .on : .off
        toggle.isEnabled = !isBusy

        switch (pending, sleepDisabled) {
        case (true?, _):
            detailLabel.stringValue = "Preventing sleep…"
        case (false?, _):
            detailLabel.stringValue = "Allowing sleep…"
        case (nil, true?):
            switch timer {
            case .endsAt(let date):
                detailLabel.stringValue = "Stays awake until \(TimerText.deadline(date, now: .now))."
            case .endFailed:
                detailLabel.stringValue = "Timer ended. Sleep is still prevented."
            case .none:
                detailLabel.stringValue = "Stays awake, even with the lid closed."
            }
        case (nil, false?):
            detailLabel.stringValue = "Sleeps normally."
        case (nil, nil):
            detailLabel.stringValue = "Couldn’t read the current setting."
        }
    }

    enum TimerStatus {
        case none
        case endsAt(Date)
        /// The timer ended but couldn't allow sleep without a password.
        case endFailed
    }

    @objc private func switchChanged() {
        onChange?(toggle.state == .on)
    }
}
