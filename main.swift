import AppKit
import ApplicationServices

let bundleID = "com.google.GeminiMacOS"

// Buttons that approve a single pending action. "Always allow" is excluded on purpose:
// it changes a persistent setting instead of answering one request.
let approveLabels: Set<String> = [
    "許可", "今回のみ許可", "このチャットを許可",
    "Allow", "Allow once", "Allow for this chat",
]
// Sidebar rows carry the task status as a label suffix, e.g. "タイトル、要確認".
let badgeLabels = ["要確認", "Needs attention"]

func hasBadge(_ label: String) -> Bool {
    badgeLabels.contains { label == $0 || label.hasSuffix("、" + $0) || label.hasSuffix(", " + $0) }
}

let badgeCooldown: TimeInterval = 30

struct Node {
    let element: AXUIElement
    let role: String
    let labels: [String]
    let depth: Int
    let inSidebar: Bool
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}

func labels(of element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
        .compactMap { attribute(element, $0) as? String }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

func walk(_ element: AXUIElement, depth: Int = 0, inSidebar: Bool = false, into nodes: inout [Node]) {
    let role = attribute(element, kAXRoleAttribute) as? String ?? ""
    guard depth < 60, role != kAXMenuBarRole else { return }
    nodes.append(Node(element: element, role: role, labels: labels(of: element), depth: depth, inSidebar: inSidebar))
    for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
        walk(child, depth: depth + 1, inSidebar: inSidebar || role == kAXOutlineRole, into: &nodes)
    }
}

func snapshot() -> [Node]? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
    var nodes: [Node] = []
    walk(AXUIElementCreateApplication(app.processIdentifier), into: &nodes)
    return nodes
}

func actions(of element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return (names as? [String]) ?? []
}

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    print("\(stamp) \(message)")
    fflush(stdout)
}

func run(interval: TimeInterval, dryRun: Bool) {
    var badgeClickedAt: [String: Date] = [:]
    log("watching \(bundleID) every \(interval)s\(dryRun ? " (dry run)" : "")")
    while true {
        defer { Thread.sleep(forTimeInterval: interval) }
        guard let nodes = snapshot() else { continue }

        if let button = nodes.first(where: { !$0.inSidebar && $0.role == kAXButtonRole && $0.labels.contains(where: approveLabels.contains) }) {
            let label = button.labels.first(where: approveLabels.contains)!
            let result = dryRun ? .success : AXUIElementPerformAction(button.element, kAXPressAction as CFString)
            log("approve \"\(label)\" -> \(result == .success ? "ok" : "error \(result.rawValue)")")
            continue
        }

        let now = Date()
        badgeClickedAt = badgeClickedAt.filter { now.timeIntervalSince($0.value) < badgeCooldown }
        for row in nodes where row.inSidebar && row.role == kAXButtonRole {
            guard let label = row.labels.first(where: hasBadge), badgeClickedAt[label] == nil else { continue }
            badgeClickedAt[label] = now
            let result = dryRun ? .success : AXUIElementPerformAction(row.element, kAXPressAction as CFString)
            log("open \"\(label)\" -> \(result == .success ? "ok" : "error \(result.rawValue)")")
            break
        }
    }
}

func dump() {
    guard let nodes = snapshot() else { fatalError("Gemini is not running") }
    for node in nodes where !node.labels.isEmpty || node.role == kAXButtonRole {
        let indent = String(repeating: " ", count: node.depth)
        print("\(indent)\(node.role) \(node.labels.map { String($0.prefix(80)) }) \(actions(of: node.element))")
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
