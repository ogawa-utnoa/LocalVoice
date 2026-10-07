import Foundation

/// AX ranges are UTF-16 offsets. A review may only replace the exact text and range captured at recording start.
public struct SelectionAnchor {
    public let text: String?
    public let selectedText: String
    public let range: NSRange?

    public init(text: String?, selectedText: String, range: NSRange?) {
        self.text = text
        self.selectedText = selectedText
        self.range = range
    }

    public var supportsReplacement: Bool {
        guard let text, let range, range.length > 0, let stringRange = Range(range, in: text) else { return false }
        return String(text[stringRange]) == selectedText
    }

    public func canReplace(text currentText: String?, selectedText currentSelection: String?, range currentRange: NSRange?) -> Bool {
        supportsReplacement && currentText == text && currentSelection == selectedText && currentRange == range
    }

    public func replacingSelection(with replacement: String) -> String? {
        guard supportsReplacement, let text, let range, let stringRange = Range(range, in: text) else { return nil }
        return text.replacingCharacters(in: stringRange, with: replacement)
    }
}
