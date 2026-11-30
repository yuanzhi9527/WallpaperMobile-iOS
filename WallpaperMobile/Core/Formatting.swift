import Foundation

/// Number/date phrasing shared by every screen. The Android build formats
/// counts with `NumberFormat` grouping and switches to 万 above 10 000, so we
/// keep the same thresholds instead of using `MeasurementFormatter` (which
/// would localise "10.000" in de-DE and break the visual rhythm).
enum Formatting {
    static func bytes(_ value: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(clamping: value))
    }

    static func grouping(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func compact(_ value: Int) -> String {
        if value >= 10_000 {
            let wan = Double(value) / 10_000
            let text = String(format: wan >= 100 ? "%.0f" : "%.1f", wan)
            return text.replacingOccurrences(of: ".0", with: "") + "万"
        }
        return grouping(value)
    }

    static func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    /// Counts that need a Chinese measure word, e.g. "5 个收藏".
    static func count(_ value: Int, _ unit: String) -> String {
        "\(grouping(value)) \(unit)"
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) 小时前" }
        if seconds < 86_400 * 30 { return "\(Int(seconds / 86_400)) 天前" }
        return Formatting.date(date)
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum DateWindows {
    static let shanghai: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    /// Parses `YYYY-MM-DD` as midnight in Asia/Shanghai, matching
    /// `WorkshopQuery.dateToEpoch` on Android.
    static func epochSeconds(fromDay text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.minute = 0
        components.second = 0
        guard let date = calendar.date(from: components) else { return nil }
        // Reject overflow such as 2024-02-31.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return Int64(date.timeIntervalSince1970)
    }

    static func isValidDay(_ text: String) -> Bool {
        text.isEmpty || epochSeconds(fromDay: text) != nil
    }
}