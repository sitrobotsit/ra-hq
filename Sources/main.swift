import Cocoa
import WebKit
import EventKit
import UniformTypeIdentifiers

// MARK: - Storage
// build.sh bakes the project's data/ folder into Info.plist (RaHQDataDir), so the data lives next to the code.
// Without it (e.g. a CI build) the app falls back to ~/Library/Application Support/Ra HQ.

enum Store {
    static let legacyDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Ra HQ", isDirectory: true)
    static let dir: URL = {
        if let p = Bundle.main.object(forInfoDictionaryKey: "RaHQDataDir") as? String, !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return legacyDir
    }()
    static var url: URL { dir.appendingPathComponent("state.json") }
    /// The last content the page has seen (loaded, saved or pushed), so our own writes aren't echoed back.
    static var last = ""

    static func prepare() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // First run with a project data folder: bring over data saved by earlier builds.
        let old = legacyDir.appendingPathComponent("state.json")
        if dir != legacyDir, !FileManager.default.fileExists(atPath: url.path),
           FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.copyItem(at: old, to: url)
        }
    }
    static func read() -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    static func load() -> String { let s = read(); last = s; return s }
    static func save(_ s: String) throws {
        // Keep one backup of the previous save, then write atomically.
        let bak = dir.appendingPathComponent("state.backup.json")
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: bak)
            try? FileManager.default.copyItem(at: url, to: bak)
        }
        last = s
        try s.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - Calendar (EventKit, i.e. the calendars in the Mac Calendar app)

final class CalendarBridge {
    let store = EKEventStore()

    func access() async throws {
        let granted: Bool
        if #available(macOS 14.0, *) {
            granted = try await store.requestFullAccessToEvents()
        } else {
            granted = try await withCheckedThrowingContinuation { c in
                store.requestAccess(to: .event) { ok, err in
                    if let err = err { c.resume(throwing: err) } else { c.resume(returning: ok) }
                }
            }
        }
        if !granted { throw BridgeError("Calendar access is off. Allow Ra HQ in System Settings > Privacy & Security > Calendars.") }
    }

    func calendars() async throws -> [[String: String]] {
        try await access()
        return store.calendars(for: .event)
            .filter { $0.allowsContentModifications }
            .map { ["id": $0.calendarIdentifier, "summary": $0.title] }
    }

    /// Text in the layout index.html already parses (day headers, title, time, calendar).
    func events(start: String, end: String) async throws -> String {
        try await access()
        let cal = Calendar.current
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"; day.locale = Locale(identifier: "en_US_POSIX")
        guard let s = day.date(from: start), let e = day.date(from: end) else { throw BridgeError("Bad dates.") }
        let pred = store.predicateForEvents(withStart: s, end: e, calendars: nil)
        let all = store.events(matching: pred)
        let head = DateFormatter(); head.locale = Locale(identifier: "en_US_POSIX"); head.dateFormat = "EEE, MMM d, yyyy"
        let hm = DateFormatter(); hm.locale = Locale(identifier: "en_US_POSIX"); hm.dateFormat = "HH:mm"
        var out = "Calendar Events\n"
        var d = s
        while d < e {
            let next = cal.date(byAdding: .day, value: 1, to: d)!
            let todays: [(ev: EKEvent, st: Date, en: Date)] = all.compactMap { ev in
                guard let st = ev.startDate else { return nil }
                let en = ev.endDate ?? st
                let overlaps = (st < next && en > d) || (st == en && st >= d && st < next)
                return overlaps ? (ev, st, en) : nil
            }.sorted { ($0.ev.isAllDay ? 0 : 1, $0.st) < ($1.ev.isAllDay ? 0 : 1, $1.st) }
            if !todays.isEmpty {
                out += "\n── \(head.string(from: d)) ──────────\n"
                for (ev, st, en) in todays {
                    let title = (ev.title ?? "").replacingOccurrences(of: "\n", with: " ")
                    out += "  \(title.isEmpty ? "(no title)" : title)\n"
                    if ev.isAllDay {
                        out += "  All day\n"
                    } else {
                        let from = st < d ? d : st
                        let to = en > next ? next : en
                        out += "  \(hm.string(from: from)) – \(hm.string(from: to))\n"
                    }
                    out += "  Calendar: \(ev.calendar.title)\n"
                }
            }
            d = next
        }
        return out
    }

    func create(_ a: [String: Any]) async throws -> [String: Any] {
        try await access()
        guard let title = a["summary"] as? String,
              let st = a["startTime"] as? String, let et = a["endTime"] as? String else { throw BridgeError("Missing event details.") }
        let tz = TimeZone(identifier: (a["timeZone"] as? String) ?? "") ?? TimeZone.current
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let start = f.date(from: st), var end = f.date(from: et) else { throw BridgeError("Bad date.") }
        let ev = EKEvent(eventStore: store)
        ev.title = title
        if (a["allDay"] as? Bool) == true {
            ev.isAllDay = true
            end = end.addingTimeInterval(-1)
        }
        ev.startDate = start
        ev.endDate = max(end, start)
        let id = a["calendarId"] as? String ?? ""
        ev.calendar = store.calendar(withIdentifier: id) ?? store.defaultCalendarForNewEvents
        try store.save(ev, span: .thisEvent)
        return ["id": ev.eventIdentifier ?? ""]
    }
}

struct BridgeError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - App

/// Transparent strip along the top edge: dragging it moves the window.
final class DragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    let cal = CalendarBridge()
    var watcher: DispatchSourceFileSystemObject?
    var pending: DispatchWorkItem?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Store.prepare()
        buildMenu()

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        if let shim = Bundle.main.url(forResource: "shim", withExtension: "js", subdirectory: "web"),
           let src = try? String(contentsOf: shim, encoding: .utf8) {
            cfg.userContentController.addUserScript(WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        if #available(macOS 13.3, *) { web.isInspectable = true }

        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        window = NSWindow(contentRect: screenFrame,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Ra HQ"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(red: 0.086, green: 0.098, blue: 0.071, alpha: 1)
        let box = NSView()
        web.frame = box.bounds; web.autoresizingMask = [.width, .height]
        box.addSubview(web)
        let strip = DragStrip(frame: NSRect(x: 0, y: box.bounds.height - 14, width: box.bounds.width, height: 14))
        strip.autoresizingMask = [.width, .minYMargin]
        box.addSubview(strip, positioned: .above, relativeTo: web)
        window.contentView = box
        window.setFrame(screenFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        watch()
        if let dir = Bundle.main.resourceURL?.appendingPathComponent("web", isDirectory: true) {
            web.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    // JS -> native
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let m = message.body as? [String: Any], let t = m["t"] as? String else { replyHandler(nil, "Bad message"); return }
        Task { @MainActor in
            do {
                switch t {
                case "load": replyHandler(Store.load(), nil)
                case "save": try Store.save(m["data"] as? String ?? "{}"); replyHandler(true, nil)
                case "calendars": replyHandler(try await cal.calendars(), nil)
                case "events": replyHandler(try await cal.events(start: m["start"] as? String ?? "", end: m["end"] as? String ?? ""), nil)
                case "create": replyHandler(try await cal.create(m["args"] as? [String: Any] ?? [:]), nil)
                default: replyHandler(nil, "Unknown request")
                }
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }

    // Open external links in the default browser.
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let u = action.request.url, u.scheme == "http" || u.scheme == "https" {
            NSWorkspace.shared.open(u); decisionHandler(.cancel)
        } else { decisionHandler(.allow) }
    }

    // Live reload: when state.json is changed by something else (e.g. Claude), hand it to the page.
    func watch() {
        let fd = open(Store.dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.pending?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.pushIfChanged() }
            self.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    func pushIfChanged() {
        let s = Store.read()
        guard !s.isEmpty, s != Store.last,
              (try? JSONSerialization.jsonObject(with: Data(s.utf8))) != nil,
              let arr = try? JSONSerialization.data(withJSONObject: [s]),
              let lit = String(data: arr, encoding: .utf8) else { return }
        Store.last = s
        web.evaluateJavaScript("window.__rahqExternal&&window.__rahqExternal(\(lit)[0])", completionHandler: nil)
    }

    @objc func reload() { web.reload() }
    @objc func zoomIn() { web.pageZoom += 0.1 }
    @objc func zoomOut() { web.pageZoom = max(0.5, web.pageZoom - 0.1) }
    @objc func zoomReset() { web.pageZoom = 1 }
    @objc func showData() {
        NSWorkspace.shared.activateFileViewerSelecting([Store.url])
    }

    @objc func importData() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType.json]
        p.message = "Choose a Ra HQ state.json to import. It replaces your current data."
        guard p.runModal() == .OK, let u = p.url, let s = try? String(contentsOf: u, encoding: .utf8),
              (try? JSONSerialization.jsonObject(with: Data(s.utf8))) != nil else { return }
        try? Store.save(s)
        web.reload()
    }

    func buildMenu() {
        let main = NSMenu()
        func add(_ menu: NSMenu, _ title: String, _ sel: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = target; menu.addItem(i)
        }
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); main.addItem(item)
            let m = NSMenu(title: title); item.submenu = m; return m
        }
        let app = submenu("Ra HQ")
        add(app, "About Ra HQ", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        add(app, "Import Data…", #selector(importData), target: self)
        add(app, "Show My Data in Finder", #selector(showData), target: self)
        app.addItem(.separator())
        add(app, "Hide Ra HQ", #selector(NSApplication.hide(_:)), "h")
        add(app, "Quit Ra HQ", #selector(NSApplication.terminate(_:)), "q")

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")

        let view = submenu("View")
        add(view, "Reload", #selector(reload), "r", target: self)
        add(view, "Actual Size", #selector(zoomReset), "0", target: self)
        add(view, "Zoom In", #selector(zoomIn), "+", target: self)
        add(view, "Zoom Out", #selector(zoomOut), "-", target: self)
        add(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let win = submenu("Window")
        add(win, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(win, "Close", #selector(NSWindow.performClose(_:)), "w")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
