import AppKit
import ApplicationServices

// Lists controls of FingerCode's windows that VoiceOver would read without a name.
func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success else { return nil }
    return value as? T
}
guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "FingerCode" }) else {
    print("not running"); exit(1)
}
let root = AXUIElementCreateApplication(app.processIdentifier)
let wanted = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let roles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXTextField", "AXTextArea", "AXRadioButton", "AXSlider"]
var total = 0, unnamed: [String: Int] = [:]
func walk(_ e: AXUIElement, _ path: String, _ depth: Int) {
    guard depth < 45 else { return }
    let role: String = attr(e, kAXRoleAttribute) ?? ""
    let named = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute].contains { ((attr(e, $0 as String) as String?) ?? "").isEmpty == false }
    if roles.contains(role) {
        total += 1
        let hasTitleUI = (attr(e, kAXTitleUIElementAttribute) as AXUIElement?) != nil
        let value = (attr(e, kAXValueAttribute) as String?) ?? ""
        let placeholder = (attr(e, kAXPlaceholderValueAttribute) as String?) ?? ""
        if !named && !hasTitleUI && placeholder.isEmpty && !(role == "AXTextArea" && !value.isEmpty) {
            var id = (attr(e, kAXSubroleAttribute) as String?) ?? ""
            if let p: AXValue = attr(e, kAXPositionAttribute), let z: AXValue = attr(e, kAXSizeAttribute) {
                var point = CGPoint.zero, size = CGSize.zero
                AXValueGetValue(p, .cgPoint, &point); AXValueGetValue(z, .cgSize, &size)
                id += " @\(Int(point.x)),\(Int(point.y)) \(Int(size.width))x\(Int(size.height))"
            }
            let kids = ((attr(e, kAXChildrenAttribute) as [AXUIElement]?) ?? []).compactMap { (attr($0, kAXValueAttribute) as String?) ?? (attr($0, kAXDescriptionAttribute) as String?) }
            id += " kids:\(kids.prefix(2))"
            unnamed["\(role) in \(path.suffix(70)) \(id)", default: 0] += 1
        }
    }
    let label = (attr(e, kAXDescriptionAttribute) as String?) ?? (attr(e, kAXTitleAttribute) as String?) ?? ""
    let next = label.isEmpty || label.count > 24 ? path : path + "/" + label
    for child in (attr(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { walk(child, next, depth + 1) }
}
for window in (attr(root, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
    let title: String = attr(window, kAXTitleAttribute) ?? ""
    if wanted.isEmpty || title.contains(wanted) { walk(window, title, 0) }
}
print("controls: \(total), unnamed: \(unnamed.values.reduce(0, +))")
for (key, count) in unnamed.sorted(by: { $0.key < $1.key }) { print("\(count)x \(key)") }
