// Local end-to-end UI tests for Robyty.
//
// Launches a throwaway copy of the app (built by scripts/ui-test.sh) against a
// fresh temp ROBYTY_ROOT per test, drives it with real key events, and checks
// results through the accessibility tree and the saved state.json.
//
// Needs Accessibility permission for the terminal running it, so it is NOT
// run in CI. CI only compiles it (via `swift build`).
//
// Usage: RobytyUITests <path to .app> [--filter <substring>]
//        RobytyUITests <path to .app> --screenshots <dir>   (README images; see Screenshots.swift)

import AppKit
import ApplicationServices
import Foundation

// MARK: - Failure

struct UIFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// MARK: - Keys

enum Key {
    static let tab: CGKeyCode = 48
    static let returnKey: CGKeyCode = 36
    static let escape: CGKeyCode = 53
}

// MARK: - Accessibility helpers

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func identifier(_ element: AXUIElement) -> String? {
    attribute(element, "AXIdentifier") as? String
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

/// Depth-first search of the app's accessibility tree.
func findElement(in root: AXUIElement, depth: Int = 0, where match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(root) { return root }
    guard depth < 40 else { return nil }
    for child in children(root) {
        if let found = findElement(in: child, depth: depth + 1, where: match) { return found }
    }
    return nil
}

func size(_ element: AXUIElement) -> CGSize? {
    guard let value = attribute(element, kAXSizeAttribute) else { return nil }
    var size = CGSize.zero
    // swiftlint:disable:next force_cast
    guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
    return size
}

// MARK: - App session

/// One launched copy of the app with its own temp data folder.
@MainActor
final class Session {
    let app: NSRunningApplication
    let ax: AXUIElement
    let root: URL

    /// `seed` can write a starting state.json/archive into the data folder
    /// before the app launches.
    static func launch(appURL: URL, seed: (URL) throws -> Void = { _ in }) async throws -> Session {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("robyty-uitest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try seed(root)

        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        config.environment = ["ROBYTY_ROOT": root.path]
        let app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        let session = Session(app: app, root: root)
        try await session.waitFor("panel with the add field", timeout: 10) {
            session.element(id: "robyty.add") != nil
        }
        return session
    }

    private init(app: NSRunningApplication, root: URL) {
        self.app = app
        self.ax = AXUIElementCreateApplication(app.processIdentifier)
        self.root = root
    }

    func quit() {
        app.forceTerminate()
        try? FileManager.default.removeItem(at: root)
    }

    // Elements

    func element(id: String) -> AXUIElement? {
        findElement(in: ax) { identifier($0) == id }
    }

    func element(help: String) -> AXUIElement? {
        findElement(in: ax) { (attribute($0, kAXHelpAttribute) as? String) == help }
    }

    var focusedID: String? {
        guard let focused = attribute(ax, kAXFocusedUIElementAttribute) else { return nil }
        // swiftlint:disable:next force_cast
        return identifier(focused as! AXUIElement)
    }

    func value(id: String) -> String? {
        guard let el = element(id: id) else { return nil }
        return attribute(el, kAXValueAttribute) as? String
    }

    /// Performs a named accessibility action (SwiftUI `.accessibilityAction(named:)`)
    /// on whichever element offers it. Used for hover-only controls, since
    /// synthetic pointer moves don't trigger SwiftUI hover.
    func perform(action name: String) throws {
        var found: (AXUIElement, String)?
        _ = findElement(in: ax) { el in
            var names: CFArray?
            guard AXUIElementCopyActionNames(el, &names) == .success,
                  let list = names as? [String] else { return false }
            if let match = list.first(where: { $0 == name || $0.contains("Name:\(name)\n") || $0.hasPrefix("Name:\(name)") }) {
                found = (el, match)
                return true
            }
            return false
        }
        guard let (el, raw) = found else { throw UIFailure("no accessibility action \"\(name)\"") }
        guard AXUIElementPerformAction(el, raw as CFString) == .success else {
            throw UIFailure("could not perform \"\(name)\"")
        }
    }

    func press(help: String) throws {
        guard let el = element(help: help) else { throw UIFailure("no control with help \"\(help)\"") }
        guard AXUIElementPerformAction(el, kAXPressAction as CFString) == .success else {
            throw UIFailure("could not press \"\(help)\"")
        }
    }

    // Keyboard

    private func post(_ event: CGEvent?) {
        event?.postToPid(app.processIdentifier)
    }

    func key(_ code: CGKeyCode, shift: Bool = false) async {
        let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        if shift {
            down?.flags = .maskShift
            up?.flags = .maskShift
        }
        post(down)
        post(up)
        await settle()
    }

    func type(_ text: String) async {
        for scalar in text.utf16 {
            var unit = scalar
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
            down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
            up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
            post(down)
            post(up)
            try? await Task.sleep(for: .milliseconds(15))
        }
        await settle()
    }

    /// Types into the focused box, then waits until box `id` shows `expected`
    /// so a following key (Return, Tab) can't race the typed text.
    func type(_ text: String, into id: String, expecting expected: String? = nil) async throws {
        await type(text)
        let want = expected ?? text
        do {
            try await waitFor("\(id) to show \"\(want)\"") { value(id: id) == want }
        } catch {
            throw UIFailure("\(id): expected \"\(want)\" after typing, got \"\(value(id: id) ?? "nil")\"")
        }
    }

    func settle() async {
        try? await Task.sleep(for: .milliseconds(250))
    }

    // Saved state

    /// Items in the saved state.json's `items` list, as raw JSON objects.
    func savedItems() -> [[String: Any]] { savedList("items") }

    /// A list (`items`, `iced`, `dismissed`, …) from the saved state.json.
    func savedList(_ key: String) -> [[String: Any]] {
        let url = root.appendingPathComponent("state.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json[key] as? [[String: Any]]
        else { return [] }
        return list
    }

    // Waiting and asserting

    func waitFor(_ what: String, timeout: Double = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw UIFailure("timed out waiting for \(what)")
    }

    func expectFocus(_ id: String, _ context: String) async throws {
        do {
            try await waitFor("focus on \(id)") { focusedID == id }
        } catch {
            throw UIFailure("\(context): expected focus on \(id), got \(focusedID ?? "nothing")")
        }
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ context: String) throws {
    guard actual == expected else {
        throw UIFailure("\(context): expected \(expected), got \(actual)")
    }
}

// MARK: - Tests

struct UITest {
    let name: String
    let body: @MainActor (Session) async throws -> Void
}

let tests: [UITest] = [
    UITest(name: "launchFocusesAddField") { s in
        try await s.expectFocus("robyty.add", "on launch")
    },

    UITest(name: "addFieldKeepsTypedText") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("hello", into: "robyty.add")
    },

    UITest(name: "returnAddsItem") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Call the bank", into: "robyty.add")
        await s.key(Key.returnKey)
        try await s.waitFor("item saved (add field shows \"\(s.value(id: "robyty.add") ?? "nil")\")") {
            s.savedItems().count == 1
        }
        try expectEqual(s.savedItems()[0]["text"] as? String, "Call the bank", "saved title")
        try expectEqual(s.value(id: "robyty.add"), "", "add field after Return")
    },

    UITest(name: "addFieldWrapsLongText") { s in
        try await s.expectFocus("robyty.add", "on launch")
        guard let field = s.element(id: "robyty.add"), let before = size(field) else {
            throw UIFailure("no size for add field")
        }
        await s.type(String(repeating: "wrap me please ", count: 6))
        guard let after = size(field) else { throw UIFailure("no size for add field after typing") }
        guard after.height > before.height + 5 else {
            throw UIFailure("add field did not grow: \(before.height) → \(after.height)")
        }
    },

    UITest(name: "tabOpensContextAndReturnSavesBoth") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Call the bank", into: "robyty.add")
        await s.key(Key.tab)
        try await s.expectFocus("robyty.addContext", "after Tab")
        try expectEqual(s.value(id: "robyty.add"), "Call the bank", "title kept after Tab")
        try await s.type("ask about the fee", into: "robyty.addContext")
        await s.key(Key.returnKey)
        try await s.waitFor("item saved") { s.savedItems().count == 1 }
        let item = s.savedItems()[0]
        try expectEqual(item["text"] as? String, "Call the bank", "saved title")
        try expectEqual(item["context"] as? String, "ask about the fee", "saved context")
        try await s.expectFocus("robyty.add", "after Return")
        try expectEqual(s.element(id: "robyty.addContext") == nil, true, "context box closed after add")
    },

    UITest(name: "shiftTabReturnsToTitle") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Call the bank", into: "robyty.add")
        await s.key(Key.tab)
        try await s.expectFocus("robyty.addContext", "after Tab")
        await s.key(Key.tab, shift: true)
        try await s.expectFocus("robyty.add", "after Shift-Tab")
        try expectEqual(s.value(id: "robyty.add"), "Call the bank", "title kept after Shift-Tab")
        // Typing after Shift-Tab appends rather than replacing the title.
        try await s.type("!", into: "robyty.add", expecting: "Call the bank!")
    },

    UITest(name: "iceAsksWhyAndSavesIt") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Redo the garden", into: "robyty.add")
        await s.key(Key.returnKey)
        try await s.waitFor("item saved") { s.savedItems().count == 1 }
        try s.perform(action: "Put on ice with an optional why")
        try await s.expectFocus("robyty.why", "after clicking ❄")
        try await s.type("waiting for spring", into: "robyty.why")
        await s.key(Key.returnKey)
        try await s.waitFor("item iced") { s.savedList("iced").count == 1 }
        try expectEqual(s.savedItems().count, 0, "today is empty")
        try expectEqual(s.savedList("iced")[0]["note"] as? String, "waiting for spring", "saved ice why")
    },

    UITest(name: "iceEscapeCancelsAndKeepsItem") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Maybe later", into: "robyty.add")
        await s.key(Key.returnKey)
        try await s.waitFor("item saved") { s.savedItems().count == 1 }
        try s.perform(action: "Put on ice with an optional why")
        try await s.expectFocus("robyty.why", "after clicking ❄")
        await s.key(Key.escape)
        try await s.waitFor("why box closed") { s.element(id: "robyty.why") == nil }
        try expectEqual(s.savedItems().count, 1, "item still on today")
        try expectEqual(s.savedList("iced").count, 0, "nothing iced")
    },

    // Regression for #6: each keystroke re-focused the note and selected it.
    UITest(name: "completionNoteKeepsTypedText") { s in
        try await s.expectFocus("robyty.add", "on launch")
        try await s.type("Ship it", into: "robyty.add")
        await s.key(Key.returnKey)
        try await s.waitFor("item saved") { s.savedItems().count == 1 }
        try s.press(help: "Complete with an optional why")
        try await s.expectFocus("robyty.why", "after clicking the ring")
        try await s.type("because", into: "robyty.why")
    },
]

// MARK: - Runner

@MainActor
func run() async -> Int32 {
    var args = Array(CommandLine.arguments.dropFirst())
    var filter: String?
    if let i = args.firstIndex(of: "--filter"), i + 1 < args.count {
        filter = args[i + 1]
        args.removeSubrange(i...(i + 1))
    }
    var screenshotDir: String?
    if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
        screenshotDir = args[i + 1]
        args.removeSubrange(i...(i + 1))
    }
    guard let appPath = args.first else {
        print("usage: RobytyUITests <path to .app> [--filter <substring>] [--screenshots <dir>]")
        return 2
    }
    // Value of kAXTrustedCheckOptionPrompt (a C global Swift 6 won't read).
    let prompt = "AXTrustedCheckOptionPrompt"
    guard AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) else {
        print("""
        ✗ Accessibility permission is missing for this terminal.
          System Settings → Privacy & Security → Accessibility: turn on your
          terminal app, then run ./scripts/ui-test.sh again.
        """)
        return 2
    }

    let appURL = URL(fileURLWithPath: appPath)
    if let screenshotDir {
        return await takeScreenshots(appURL: appURL, into: URL(fileURLWithPath: screenshotDir))
    }
    let selected = tests.filter { filter == nil || $0.name.contains(filter!) }
    var failed = 0
    for test in selected {
        var session: Session?
        do {
            let s = try await Session.launch(appURL: appURL)
            session = s
            try await test.body(s)
            print("ok   \(test.name)")
        } catch {
            failed += 1
            print("FAIL \(test.name): \(error)")
        }
        session?.quit()
        try? await Task.sleep(for: .milliseconds(300))
    }
    print("\(selected.count - failed) passed, \(failed) failed, \(selected.count) run")
    return failed == 0 ? 0 : 1
}

let code = await run()
exit(code)
