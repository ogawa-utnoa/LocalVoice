import SwiftUI
import AppKit

public struct SelectionEditReviewView: View {
    let originalText: String
    let instruction: String
    let appName: String
    let supportsReplacement: Bool
    let onApply: @MainActor (String) async -> String?
    let onCopy: @MainActor (String) -> Void
    let onCancel: @MainActor () -> Void
    @State private var candidate: String
    @State private var applying = false
    @State private var message = ""

    public init(originalText: String, instruction: String, candidate: String, appName: String, supportsReplacement: Bool,
                onApply: @escaping @MainActor (String) async -> String?, onCopy: @escaping @MainActor (String) -> Void,
                onCancel: @escaping @MainActor () -> Void) {
        self.originalText = originalText; self.instruction = instruction; self.appName = appName
        self.supportsReplacement = supportsReplacement
        self.onApply = onApply; self.onCopy = onCopy; self.onCancel = onCancel
        _candidate = State(initialValue: candidate)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("音声で書き換え").font(.title2).bold()
            Text("依頼：\(instruction)").font(.callout).foregroundStyle(.secondary).lineLimit(3)
            HStack { Text("元の文章").bold(); Spacer(); Text(appName).font(.caption).foregroundStyle(.secondary) }
            ScrollView { Text(originalText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .frame(height: 115).background(Color(nsColor: .textBackgroundColor)).cornerRadius(6)
            Text("書き換え結果（必要ならここで修正できます）").bold()
            TextEditor(text: $candidate).font(.body).padding(6).frame(minHeight: 135)
                .background(Color(nsColor: .textBackgroundColor)).cornerRadius(6).disabled(applying)
            Text("元の文章はまだ変更していません。日時・金額・名前を確認してから反映してください。")
                .font(.caption).foregroundStyle(.secondary)
            if !supportsReplacement {
                Text("選択箇所を確認できないアプリでは、結果をコピーして使ってください。")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("キャンセル", action: onCancel).keyboardShortcut(.cancelAction).disabled(applying)
                Spacer()
                Button("結果をコピー") { onCopy(candidate) }.disabled(applying || candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(applying ? "反映中…" : "選択文に反映") {
                    applying = true
                    Task { @MainActor in
                        message = await onApply(candidate) ?? ""
                        applying = false
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled(applying || !supportsReplacement || candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // No Return shortcut: confirmation must be explicit, not a key still held when recording stops.
            }
        }.padding(22).frame(minWidth: 610, minHeight: 525)
    }
}

@MainActor
public final class SelectionEditReviewController: NSObject, NSWindowDelegate {
    public static let shared = SelectionEditReviewController()
    private var window: NSWindow?
    private var onCancel: (() -> Void)?
    private var applying = false

    public func show(selection: CapturedSelection, request: SelectionEditRequest, result: SelectionEditResult,
                     onApply: @escaping @MainActor (String) async -> String?, onCopy: @escaping @MainActor (String) -> Void,
                     onCancel: @escaping @MainActor () -> Void) {
        closeWithoutCancel()
        self.onCancel = onCancel
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 565),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "LocalVoice — 書き換え結果の確認"
        window.identifier = NSUserInterfaceItemIdentifier("LocalVoice.SelectionEditReview")
        window.minSize = NSSize(width: 650, height: 565)
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: SelectionEditReviewView(
            originalText: request.text, instruction: request.instruction, candidate: result.text,
            appName: selection.appName, supportsReplacement: selection.anchor.supportsReplacement,
            onApply: { [weak self] candidate in
                self?.applying = true
                let error = await onApply(candidate)
                self?.applying = false
                if error == nil { self?.closeWithoutCancel() } else { self?.bringToFront() }
                return error
            }, onCopy: { [weak self] candidate in onCopy(candidate); self?.closeWithoutCancel() },
            onCancel: { [weak self] in onCancel(); self?.closeWithoutCancel() }))
        self.window = window
        window.center()
        bringToFront()
    }

    public func bringToFront() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool { !applying }

    public func windowWillClose(_ notification: Notification) {
        let cancel = onCancel
        onCancel = nil
        window = nil
        cancel?()
    }

    private func closeWithoutCancel() {
        onCancel = nil
        window?.close()
        window = nil
    }
}
