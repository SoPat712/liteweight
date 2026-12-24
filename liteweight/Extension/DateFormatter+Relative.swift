// Dates as people say them.

import Foundation

extension DateFormatter {
    /// "Today at 9:41 AM"
    static let relativeDateAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
