import SwiftUI
import WidgetKit

@main
struct SleeplessWidgets: WidgetBundle {
    var body: some Widget {
        SleepStatusWidget()
        SleepControl()
    }
}
