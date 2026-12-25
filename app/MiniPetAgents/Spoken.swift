import AppKit
import ApplicationServices

/// What VoiceOver finds in the app's own windows, in the order it reads it. The
/// app asks itself, through the door that VoiceOver uses, so the checks need
/// neither VoiceOver nor anybody's screen.
struct Spoken: CustomStringConvertible {
    let element: AXUIElement
    let role: String, label: String, value: String, help: String
    let isSelected: Bool, isEnabled: Bool, actions: [String]

    var description: String {
        [role, label.isEmpty ? "(no name)" : "“\(label)”", value.isEmpty ? "" : "= \(value.prefix(200))", help.isEmpty ? "" : "(\(help))",
         isSelected ? "selected" : "", isEnabled ? "" : "disabled", actions.isEmpty ? "" : "[\(actions.joined(separator: ", "))]"].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The app's windows by their titles, as far as they can be seen: one that is
    /// behind another is left out.
    static func windows() -> [(title: String, element: AXUIElement)] {
        let app = AXUIElementCreateApplication(getpid())
        AXUIElementSetMessagingTimeout(app, 2)
        return (values(app, [kAXWindowsAttribute])[0] as? [AXUIElement] ?? []).map { (values($0, [kAXTitleAttribute])[0] as? String ?? "", $0) }
    }

    static func all(in element: AXUIElement, depth: Int = 0) -> [Spoken] {
        guard depth < 40 else { return [] }
        let v = values(element, [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
                                 kAXSelectedAttribute, kAXEnabledAttribute, kAXTitleUIElementAttribute, kAXChildrenAttribute])
        func text(_ i: Int) -> String { v[i] as? String ?? (v[i] as? NSNumber)?.stringValue ?? "" }
        let role = text(0).replacingOccurrences(of: "AX", with: "")
        if role == "ScrollBar" { return [] }
        var name = text(2).isEmpty ? text(1) : text(2)
        // Named by the text beside it.
        if name.isEmpty, let title = v[7] { name = values(title as! AXUIElement, [kAXValueAttribute])[0] as? String ?? "" }
        var found: CFArray?
        AXUIElementCopyActionNames(element, &found)
        // One of our own reads "Name:Sign in\nTarget:…".
        let actions = (found as? [String] ?? []).filter { $0.hasPrefix("Name:") }.map { String($0.dropFirst(5).prefix { $0 != "\n" }) }
        let own = Spoken(element: element, role: role, label: name, value: text(3), help: text(4),
                         isSelected: v[5] as? Bool ?? false, isEnabled: v[6] as? Bool ?? true, actions: actions)
        let children = (v[8] as? [AXUIElement] ?? []).flatMap { all(in: $0, depth: depth + 1) }
        let isPlain = ["Group", "ScrollArea", "OpaqueProviderGroup", "Window", "Unknown", ""].contains(own.role) && own.label.isEmpty && own.value.isEmpty
        return (depth == 0 || isPlain ? [] : [own]) + children
    }

    static func press(_ one: Spoken) -> Bool { AXUIElementPerformAction(one.element, kAXPressAction as CFString) == .success }

    private static func values(_ element: AXUIElement, _ names: [String]) -> [Any?] {
        var found: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &found) == .success, let found = found as? [Any], found.count == names.count
        else { return names.map { _ in nil } }
        // What an element doesn't have comes back as an error in its place.
        return found.map { CFGetTypeID($0 as CFTypeRef) == AXValueGetTypeID() && AXValueGetType($0 as! AXValue) == .axError || $0 is NSNull ? nil : $0 }
    }

    /// What would confuse somebody who hears one window's words.
    static func problems(in words: [Spoken], isNotch: Bool) -> [String] {
        let controls: Set = ["Button", "TextField", "TextArea", "CheckBox", "PopUpButton", "RadioButton", "Link", "MenuButton"]
        var out = words.filter { controls.contains($0.role) && $0.label.isEmpty }.map { "has no name: \($0)" }
        guard isNotch else { return out }
        out += words.filter { $0.role == "Image" }.map { "is only decoration: \($0)" }
        out += zip(words, words.dropFirst()).filter { $0.role == $1.role && $0.label == $1.label && $0.value == $1.value }.map { "is there twice: \($0.0)" }
        // One tab, and one pet at the front.
        if words.filter(\.isSelected).count > 2 { out.append("too much is selected") }
        return out
    }
}
