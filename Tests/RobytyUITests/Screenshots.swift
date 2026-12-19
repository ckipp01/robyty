// README screenshots: `./scripts/screenshots.sh`.
//
// Seeds a temp data folder with a sample board (today, tomorrow, ice, and two
// weeks of close archives for the overview), launches the throwaway app on
// it, and captures the panel window on each view with `screencapture`.
//
// Needs Screen Recording permission for the terminal as well as
// Accessibility: without it macOS won't capture another app's window.

import AppKit
import ApplicationServices
import Foundation

// MARK: - Sample board

enum SampleBoard {
    static let stayDays = 5

    private static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        // Board days follow Europe/Amsterdam, like the app.
        cal.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .current
        return cal
    }

    private static func day(_ offset: Int, hour: Int = 9) -> Date {
        let cal = calendar
        let start = cal.startOfDay(for: Date())
        let shifted = cal.date(byAdding: .day, value: offset, to: start) ?? start
        return cal.date(byAdding: .hour, value: hour, to: shifted) ?? shifted
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func item(
        _ id: String,
        _ text: String,
        created: Date,
        done: Date? = nil,
        nights: Int = 0,
        context: String? = nil,
        note: String? = nil
    ) -> [String: Any] {
        var json: [String: Any] = [
            "id": id,
            "text": text,
            "created_at": iso(created),
            "done_at": done.map(iso) ?? NSNull(),
            "nights": nights,
            "carried": nights >= stayDays - 1,
        ]
        if let context { json["context"] = context }
        if let note { json["note"] = note }
        return json
    }

    static func write(into root: URL) throws {
        let items: [[String: Any]] = [
            item("s1", "Reply to the vendor about the renewal", created: day(0),
                 context: "Quote came in high, worth a counter"),
            item("s2", "Review the onboarding docs PR", created: day(-1), nights: 1),
            item("s3", "Book the car in for its service", created: day(-4), nights: stayDays - 1),
            item("s4", "Draft notes for the planning meeting", created: day(0),
                 done: day(0, hour: 11), note: "Shared in the team doc"),
            item("s5", "Pay the electricity bill", created: day(0), done: day(0, hour: 10)),
        ]
        let pending: [[String: Any]] = [
            item("s6", "Prep slides for the Monday sync", created: day(0)),
        ]
        let iced: [[String: Any]] = [
            item("s7", "Redo the garden beds", created: day(-9), note: "Waiting for spring"),
            item("s8", "Try the sourdough recipe", created: day(-6)),
        ]
        let state: [String: Any] = [
            "version": 1,
            "date": stamp(day(0)),
            "stay_days": stayDays,
            "skip_weekends": false,
            "open_count": 3,
            "items": items,
            "pending": pending,
            "iced": iced,
            "dismissed": [],
        ]
        try writeJSON(state, to: root.appendingPathComponent("state.json"))

        // Two weeks of closed days, so the overview has this week, last week
        // and an average to compare.
        let archive = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let counts = [4, 3, 5, 1, 0, 6, 4, 2, 5, 3, 0, 1, 4, 3]
        for (i, count) in counts.enumerated() {
            let date = day(-(i + 1), hour: 18)
            let done = (0..<count).map { n in
                item("a\(i)-\(n)", "Finished task \(n + 1)", created: day(-(i + 1)), done: date)
            }
            let json: [String: Any] = [
                "date": stamp(date),
                "closed_at": iso(date),
                "close_kind": "manual",
                "completed": done,
                "carried": [],
                "dropped": [],
            ]
            try writeJSON(json, to: archive.appendingPathComponent("\(stamp(date)).json"))
        }
    }

    private static func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Capture

extension Session {
    /// Presses the button labelled `title` (SwiftUI puts a plain button's
    /// label in its title or description).
    func press(title: String) throws {
        let el = findElement(in: ax) { el in
            guard (attribute(el, kAXRoleAttribute) as? String) == (kAXButtonRole as String) else { return false }
            return (attribute(el, kAXTitleAttribute) as? String) == title
                || (attribute(el, kAXDescriptionAttribute) as? String) == title
        }
        guard let el else { throw UIFailure("no button \"\(title)\"") }
        // SwiftUI often answers kAXErrorFailure for a button whose action
        // rebuilds the view (switching tabs), even though the press went
        // through, so only other errors count as a failure.
        let result = AXUIElementPerformAction(el, kAXPressAction as CFString)
        guard result == .success || result == .failure else {
            throw UIFailure("could not press \"\(title)\" (AXError \(result.rawValue))")
        }
    }

    /// The app's largest on-screen window: the board panel.
    func panelWindowID() -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier }
        func area(_ w: [String: Any]) -> CGFloat {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return 0 }
            return (b["Width"] ?? 0) * (b["Height"] ?? 0)
        }
        guard let best = mine.max(by: { area($0) < area($1) }) else { return nil }
        return best[kCGWindowNumber as String] as? CGWindowID
    }

    func capture(to url: URL) async throws {
        try? await Task.sleep(for: .milliseconds(700))
        guard let id = panelWindowID() else { throw UIFailure("no window to capture") }
        try? FileManager.default.removeItem(at: url)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -x: no sound, -o: no shadow, -l: just this window.
        task.arguments = ["-x", "-o", "-l", String(id), url.path]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else {
            throw UIFailure("""
            screencapture failed for \(url.lastPathComponent). Is Screen Recording on for this \
            terminal? (System Settings → Privacy & Security → Screen & System Audio Recording)
            """)
        }
        print("ok   \(url.lastPathComponent)")
    }
}

@MainActor
func takeScreenshots(appURL: URL, into dir: URL) async -> Int32 {
    var session: Session?
    defer { session?.quit() }
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = try await Session.launch(appURL: appURL, seed: SampleBoard.write)
        session = s
        try await s.capture(to: dir.appendingPathComponent("today.png"))
        try s.press(title: "ice")
        try await s.capture(to: dir.appendingPathComponent("ice.png"))
        try s.press(title: "overview")
        try await s.capture(to: dir.appendingPathComponent("overview.png"))
        try s.press(title: "today")
        await s.settle()
        try s.press(title: "close day")
        try await s.capture(to: dir.appendingPathComponent("close-day.png"))
        return 0
    } catch {
        print("FAIL screenshots: \(error)")
        return 1
    }
}
