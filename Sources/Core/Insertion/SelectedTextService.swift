import Foundation
import AppKit
import ApplicationServices

public struct CapturedSelection {
    public let anchor: SelectionAnchor
    public let appName: String
    let element: AXUIElement
    let processID: pid_t
}

/// Selection retrieval and replacement stay on the main actor. Nothing is written until the review's Apply button.
@MainActor
public enum SelectedTextService {
    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let text = value as? String { return text }
        return (value as? NSAttributedString)?.string
    }

    private static func selectedRange(_ element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    public static func capture() async throws -> CapturedSelection {
        guard AccessibilityService.shared.isAccessibilityTrusted() else {
            AccessibilityService.shared.requestPermissionIfNeeded()
            throw SelectionEditError.accessibilityRequired
        }
        let focus = InputTargetDetector.getFocusedElement()
        guard !focus.isSecure, let element = focus.element else { throw SelectionEditError.noSelection }
        var processID: pid_t = 0
        guard AXUIElementGetPid(element, &processID) == .success,
              processID != ProcessInfo.processInfo.processIdentifier else { throw SelectionEditError.noSelection }
        let wholeText = string(element, kAXValueAttribute)
        let range = selectedRange(element)
        var selection = string(element, kAXSelectedTextAttribute)
        if selection?.isEmpty != false {
            // Some browser/read-only selections are only available via Copy. Restore every clipboard type afterwards.
            let supportedRoles = [kAXTextAreaRole, kAXTextFieldRole, kAXStaticTextRole, "AXWebArea", kAXGroupRole]
            guard supportedRoles.contains(focus.role ?? "") else { throw SelectionEditError.noSelection }
            let clipboard = ClipboardService.shared
            await clipboard.waitForModifierRelease()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID else { throw SelectionEditError.noSelection }
            let previous = clipboard.snapshot()
            let before = NSPasteboard.general.changeCount
            guard clipboard.sendCopyEvent() else { throw SelectionEditError.noSelection }
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if NSPasteboard.general.changeCount != before { break }
            }
            let copiedVersion = NSPasteboard.general.changeCount
            if copiedVersion != before { selection = NSPasteboard.general.string(forType: .string) }
            if NSPasteboard.general.changeCount == copiedVersion && copiedVersion != before { clipboard.restore(previous) }
        }
        guard let selection, !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SelectionEditError.noSelection }
        guard selection.count <= 1500 else { throw SelectionEditError.textTooLong }
        return CapturedSelection(anchor: SelectionAnchor(text: wholeText, selectedText: selection, range: range),
                                 appName: focus.appName ?? "元のアプリ", element: element, processID: processID)
    }

    private static func unchanged(_ selection: CapturedSelection) -> Bool {
        selection.anchor.canReplace(text: string(selection.element, kAXValueAttribute),
            selectedText: string(selection.element, kAXSelectedTextAttribute), range: selectedRange(selection.element))
    }

    /// Returns a message when replacement cannot be confirmed. No fallback paste into an unrelated current field.
    public static func replace(_ selection: CapturedSelection, with candidate: String) async -> String? {
        guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "書き換え結果が空です。" }
        guard AccessibilityService.shared.isAccessibilityTrusted(), selection.anchor.supportsReplacement,
              let app = NSRunningApplication(processIdentifier: selection.processID), !app.isTerminated,
              unchanged(selection), let expected = selection.anchor.replacingSelection(with: candidate) else {
            return "元の文章または選択箇所が変わったため、反映していません。結果をコピーして使ってください。"
        }
        app.activate(options: [])
        _ = AXUIElementSetAttributeValue(selection.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == selection.processID { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        await ClipboardService.shared.waitForModifierRelease()
        let focus = InputTargetDetector.getFocusedElement()
        guard !focus.isSecure, NSWorkspace.shared.frontmostApplication?.processIdentifier == selection.processID,
              let element = focus.element, CFEqual(element, selection.element), unchanged(selection) else {
            return "元の入力欄を確認できないため、反映していません。結果をコピーして使ってください。"
        }
        ClipboardService.shared.copyToClipboard(candidate)
        guard ClipboardService.shared.sendPasteEvent() else { return "反映できませんでした。結果はクリップボードに保存しています。" }
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if string(selection.element, kAXValueAttribute) == expected { return nil }
        }
        return "反映の完了を確認できませんでした。元の文章を確認してください。結果はクリップボードにも保存しています。"
    }
}
