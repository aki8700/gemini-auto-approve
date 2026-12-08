import AppKit
import ApplicationServices

let bundleID = "com.google.GeminiMacOS"

// Buttons that approve a single pending action. "Always allow" is excluded on purpose:
// it changes a persistent setting instead of answering one request.
let approveLabels: Set<String> = [
    "許可", "今回のみ許可", "このチャットを許可",
    "Allow", "Allow once", "Allow for this chat",
]
// Buttons append a shortcut hint: "許可、キーボード ショートカットは Command+Return キー".
func isApprove(_ label: String) -> Bool {
    let name = label.components(separatedBy: "、").first!.components(separatedBy: ", ").first!
    return approveLabels.contains(name)
}

// Sidebar rows carry the task status as a label suffix, e.g. "タイトル、要確認".
let badgeLabels = ["要確認", "Needs attention"]

/// The conversation title of a sidebar label that ends in a badge, or nil.
func waitingTitle(_ label: String) -> String? {
    for badge in badgeLabels {
        for separator in ["、", ", "] where label.hasSuffix(separator + badge) {
            return String(label.dropLast(separator.count + badge.count))
        }
    }
    return nil
}

let badgeCooldown: TimeInterval = 30

// Every AX call is served on Gemini's main thread, and a busy chat holds ~1000 elements
// (a full walk measured 17-20 s). So each element costs one round trip, and searches stop early.
struct Element {
    let ref: AXUIElement
    let role: String
    let labels: [String]
    let children: [AXUIElement]

    static let fetched = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXChildrenAttribute] as CFArray

    init?(_ ref: AXUIElement) {
        var values: CFArray?
        AXUIElementCopyMultipleAttributeValues(ref, Element.fetched, [], &values)
        guard let v = values as? [AnyObject], v.count == 5, let role = v[0] as? String else { return nil }
        self.ref = ref
        self.role = role
        labels = v[1...3].compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        children = (v[4] as? [AXUIElement]) ?? []
    }
}

/// Depth-first search that never enters `skip` subtrees, reads at most `budget` elements,
/// and returns the first match.
func find(_ ref: AXUIElement, reversed: Bool = false, budget: Int = .max, skip: (Element) -> Bool = { _ in false },
          where match: (Element) -> Bool) -> Element? {
    var left = budget
    func search(_ ref: AXUIElement, _ depth: Int) -> Element? {
        left -= 1
        guard left >= 0, depth < 60, let e = Element(ref), !skip(e) else { return nil }
        if match(e) { return e }
        for child in reversed ? e.children.reversed() : e.children {
            if let hit = search(child, depth + 1) { return hit }
        }
        return nil
    }
    return search(ref, 0)
}

func visit(_ ref: AXUIElement, depth: Int = 0, _ body: (Element, Int) -> Void) {
    guard depth < 60, let e = Element(ref), e.role != kAXMenuBarRole else { return }
    body(e, depth)
    for child in e.children { visit(child, depth: depth + 1, body) }
}

func values(_ ref: AXUIElement, _ names: [String]) -> [AnyObject]? {
    var result: CFArray?
    AXUIElementCopyMultipleAttributeValues(ref, names as CFArray, [], &result)
    guard let v = result as? [AnyObject], v.count == names.count else { return nil }
    return v
}

/// Visible sidebar rows waiting for the user. The outline holds ~300 rows and reading a row
/// button's children costs ~0.1 s on Gemini's side, so only visible rows are read (~10 ms),
/// and buttons are read for role and description and never entered.
func waitingRows(in outline: AXUIElement) -> [(ref: AXUIElement, title: String)] {
    func scan(_ ref: AXUIElement, _ depth: Int) -> [(ref: AXUIElement, title: String)] {
        guard depth < 4, let v = values(ref, [kAXRoleAttribute, kAXDescriptionAttribute]) else { return [] }
        if v[0] as? String == kAXButtonRole {
            return (v[1] as? String).flatMap(waitingTitle).map { [(ref, $0)] } ?? []
        }
        let children = values(ref, [kAXChildrenAttribute])?.first as? [AXUIElement] ?? []
        return children.flatMap { scan($0, depth + 1) }
    }
    let rows = values(outline, [kAXVisibleRowsAttribute])?.first as? [AXUIElement] ?? []
    return rows.flatMap { scan($0, 0) }
}

/// Title of the conversation shown in the main window ("Gemini - <title>").
func openTitle(_ app: AXUIElement) -> String? {
    guard let window = values(app, [kAXMainWindowAttribute])?.first,
          let title = values(window as! AXUIElement, [kAXTitleAttribute])?.first as? String else { return nil }
    return title.hasPrefix("Gemini - ") ? String(title.dropFirst("Gemini - ".count)) : title
}

func geminiApp() -> AXUIElement? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        .map { AXUIElementCreateApplication($0.processIdentifier) }
}

func press(_ e: AXUIElement) -> String {
    let result = AXUIElementPerformAction(e, kAXPressAction as CFString)
    return result == .success ? "ok" : "error \(result.rawValue)"
}

func log(_ message: String) {
    print("\(ISO8601DateFormatter().string(from: Date())) \(message)")
    fflush(stdout)
}

func run(interval: TimeInterval, dryRun: Bool) {
    var sidebar: AXUIElement?
    var openedAt: [String: Date] = [:]
    let skipped = { (e: Element) in e.role == kAXMenuBarRole || e.role == kAXOutlineRole }
    // The confirmation card sits at the end of the open chat, so a reversed search reaches it
    // within a few hundred elements; the budget keeps a long chat without a card cheap.
    func approveButton(_ app: AXUIElement) -> Element? {
        find(app, reversed: true, budget: 400, skip: skipped) { $0.role == kAXButtonRole && $0.labels.contains(where: isApprove) }
    }
    func approve(_ app: AXUIElement) -> Bool {
        guard let button = approveButton(app) else { return false }
        let label = button.labels.first(where: isApprove)!
        log("approve \"\(label)\" in \"\(openTitle(app) ?? "?")\" -> \(dryRun ? "dry run" : press(button.ref))")
        return true
    }

    log("watching \(bundleID) every \(interval)s\(dryRun ? " (dry run)" : "")")
    while true {
        defer { Thread.sleep(forTimeInterval: interval) }
        guard let app = geminiApp() else { sidebar = nil; continue }
        if sidebar.flatMap({ values($0, [kAXRoleAttribute])?.first as? String }) != kAXOutlineRole {
            sidebar = find(app, skip: { $0.role == kAXMenuBarRole }) { $0.role == kAXOutlineRole }?.ref
        }
        guard let sidebar else { continue }
        // Idle cost per cycle: visible sidebar rows and the window title, ~10 ms.
        let waiting = waitingRows(in: sidebar)
        guard !waiting.isEmpty else { continue }
        let open = openTitle(app)
        if waiting.contains(where: { $0.title == open }), approve(app) { continue }

        let now = Date()
        openedAt = openedAt.filter { now.timeIntervalSince($0.value) < badgeCooldown }
        guard let row = waiting.first(where: { openedAt[$0.title] == nil && $0.title != open }) else { continue }

        openedAt[row.title] = now
        // Pressing a row opens the chat but reports kAXErrorAttributeUnsupported (-25205).
        log("open \"\(row.title)\" -> \(dryRun ? "dry run" : press(row.ref))")
        guard !dryRun else { continue }
        // Wait for the card to render instead of the next full cycle.
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.3)
            if approve(app) { break }
        }
    }
}

func dump() {
    guard let app = geminiApp() else { fatalError("Gemini is not running") }
    visit(app) { e, depth in
        guard !e.labels.isEmpty || e.role == kAXButtonRole else { return }
        print("\(String(repeating: " ", count: depth))\(e.role) \(e.labels.map { String($0.prefix(80)) })")
    }
}

let args = CommandLine.arguments.dropFirst()
let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
// Prompt once, then wait for the grant instead of exiting: a restart would prompt again.
if !AXIsProcessTrustedWithOptions(prompt) {
    log("waiting for Accessibility permission: System Settings > Privacy & Security > Accessibility")
    while !AXIsProcessTrusted() { Thread.sleep(forTimeInterval: 5) }
}
switch args.first {
case "dump": dump()
case "run", nil:
    let interval = args.firstIndex(of: "--interval").flatMap { Double(args[args.index(after: $0)]) } ?? 1.5
    run(interval: interval, dryRun: args.contains("--dry-run"))
default:
    print("usage: gemini-auto-approve [run [--interval SEC] [--dry-run] | dump]")
    exit(64)
}
