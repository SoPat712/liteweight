// Asks WidgetKit to refresh one of the app's widgets.

import os.log
import WidgetKit

extension WidgetKind {
    func reload() {
        os_log("Reloading the timelines of %{public}@", log: .widgets, type: .debug, rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: rawValue)
    }
}
