import SwiftUI
import UIKit
import HubNative

/// What the buttons around a note need to know about its text.
@MainActor
final class HubNoteTools: ObservableObject {
    @Published var editing = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    weak var editor: HubNoteEditorCoordinator?

    func show(_ history: HubNoteHistory) {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
    }
}

/// The note's own undo steps replace the system's, which lose their place
/// when a list or a picture changes the text.
final class HubNoteUITextView: UITextView {
    var widthChanged: (() -> Void)?
    private var width: CGFloat = 0

    static func make() -> HubNoteUITextView {
        if #available(iOS 16.0, *) { return HubNoteUITextView(usingTextLayoutManager: false) }
        return HubNoteUITextView()
    }

    override var undoManager: UndoManager? { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - width) > 0.5 else { return }
        width = bounds.width
        widthChanged?()
    }
}

/// Under the note, and above the keyboard while writing: style, checklist,
/// voice, attachments.
struct HubNoteBar: View {
    @ObservedObject var tools: HubNoteTools
    @ObservedObject var dictation: HubDictation
    let talk: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HubHairline()
            if let notice = dictation.notice ?? (dictation.phase == .listening ? String(localized: "Listening… tap to stop") : nil) {
                Text(notice).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 20).padding(.top, 8)
            }
            HStack(spacing: 0) {
                styles
                Spacer(minLength: 0)
                Button { tools.editor?.toggleChecklist() } label: { icon("checklist") }
                    .accessibilityLabel("Checklist")
                    .accessibilityIdentifier("hub.note.checklist")
                Spacer(minLength: 0)
                microphone
                Spacer(minLength: 0)
                attachments
                Spacer(minLength: 0)
                if tools.editing {
                    Button { tools.editor?.textView?.resignFirstResponder() } label: { icon("keyboard.chevron.compact.down") }
                        .accessibilityLabel("Hide keyboard")
                } else {
                    Button { insert { $0.presentDrawing(existing: nil, replacing: nil) } } label: { icon("pencil.tip.crop.circle") }
                        .accessibilityLabel("Drawing")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
        .buttonStyle(.hub)
        .foregroundStyle(HubWorkspacePalette.icon)
        .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea(.container, edges: .bottom))
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.title3).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var microphone: some View {
        Button(action: talk) {
            ZStack {
                Circle().fill(HubWorkspacePalette.accent)
                if dictation.phase == .starting || dictation.phase == .finishing {
                    ProgressView().controlSize(.small).tint(HubWorkspacePalette.onAccent)
                } else {
                    Image(systemName: dictation.phase == .listening ? "stop.fill" : "mic.fill").font(.body.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(HubWorkspacePalette.onAccent)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .accessibilityLabel(dictation.isActive ? "Stop voice typing" : "Type with your voice")
        .accessibilityIdentifier("hub.note.mic")
    }

    private var styles: some View {
        Menu {
            style("Title", .title)
            style("Heading", .heading)
            style("Subheading", .subheading)
            style("Body", .body)
            style("Monospaced", .monospaced)
            Divider()
            style("Bulleted List", .bullet, icon: "list.bullet")
            style("Dashed List", .dashed, icon: "list.dash")
            style("Numbered List", .numbered, icon: "list.number")
            style("Block Quote", .quote, icon: "text.quote")
            Divider()
            Button { tools.editor?.toggleInline(.hubBold) } label: { Label("Bold", systemImage: "bold") }
            Button { tools.editor?.toggleInline(.hubItalic) } label: { Label("Italic", systemImage: "italic") }
            Button { tools.editor?.toggleInline(.hubStrike) } label: { Label("Strikethrough", systemImage: "strikethrough") }
            Divider()
            Button { tools.editor?.shiftIndent(1) } label: { Label("Indent", systemImage: "increase.indent") }
            Button { tools.editor?.shiftIndent(-1) } label: { Label("Outdent", systemImage: "decrease.indent") }
        } label: { icon("textformat") }
        .accessibilityLabel("Text style")
    }

    @ViewBuilder private func style(_ title: LocalizedStringKey, _ kind: HubNoteLineKind, icon: String? = nil) -> some View {
        Button {
            tools.editor?.startWriting()
            tools.editor?.setKind(kind)
        } label: {
            if let icon { Label(title, systemImage: icon) } else { Text(title) }
        }
    }

    private var attachments: some View {
        Menu {
            Button { insert { $0.pickPhotos() } } label: { Label("Choose Photo", systemImage: "photo.on.rectangle") }
            Button { insert { $0.takePhoto() } } label: { Label("Take Photo", systemImage: "camera") }
            Button { insert { $0.scan() } } label: { Label("Scan Documents", systemImage: "doc.viewfinder") }
            Button { insert { $0.presentTable(rows: [["", ""], ["", ""]], replacing: nil) } } label: { Label("Table", systemImage: "tablecells") }
            Button { insert { $0.presentDrawing(existing: nil, replacing: nil) } } label: { Label("Drawing", systemImage: "pencil.tip.crop.circle") }
        } label: { icon("paperclip") }
        .accessibilityLabel("Attach")
    }

    private func insert(_ work: (HubNoteEditorCoordinator) -> Void) {
        guard let editor = tools.editor else { return }
        editor.placeCaret()
        work(editor)
    }
}

// Undo, voice typing, finding text and tidying lists.
extension HubNoteEditorCoordinator {
    /// While only reading, new things go to the end of the note.
    func placeCaret() {
        guard let textView, !textView.isEditable, textView.selectedRange.length == 0 else { return }
        textView.selectedRange = NSRange(location: storage.length, length: 0)
    }

    /// A style needs a line to go to: the chosen text, or the caret.
    func startWriting() {
        guard let textView, !textView.isEditable, textView.selectedRange.length == 0 else { return }
        beginEditing(at: storage.length)
    }

    func undo() { if let step = history.undo() { show(step) } }
    func redo() { if let step = history.redo() { show(step) } }

    private func show(_ step: HubNoteHistory.Step) {
        guard let textView else { return }
        if let spoken { spoken.stop(); endDictation() }
        let offset = textView.contentOffset
        fill(step.markdown)
        textView.selectedRange = NSRange(location: min(step.caret, storage.length), length: 0)
        textView.setContentOffset(offset, animated: false)
        if textView.isEditable {
            textViewDidChangeSelection(textView)
            textView.scrollRangeToVisible(textView.selectedRange)
        }
        tools?.show(history)
        changed(step.markdown)
    }

    func rewriteLists(_ change: ([HubNoteLine]) -> [HubNoteLine]) {
        guard let textView else { return }
        let offset = textView.contentOffset
        fill(HubNoteMarkdown.render(change(HubNoteMarkdown.parse(serialize()))))
        textView.selectedRange = NSRange(location: storage.length, length: 0)
        textView.setContentOffset(offset, animated: false)
        notify()
    }

    @available(iOS 16.0, *)
    func find() {
        guard let textView else { return }
        textView.isFindInteractionEnabled = true
        textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    // MARK: Voice typing

    /// Spoken words go where the caret is, or on a new line at the end.
    func beginDictation(stop: @escaping () -> Void) {
        guard let textView else { return }
        let writing = textView.isEditable
        let at = writing ? NSMaxRange(textView.selectedRange) : storage.length
        var lead = ""
        if at > 0, let last = Unicode.Scalar((storage.string as NSString).character(at: at - 1)) {
            if last == "\n" || last == "\t" { lead = "" }
            else if !writing { lead = "\n" }
            else if !CharacterSet.whitespaces.contains(last) { lead = " " }
        }
        spoken = (NSRange(location: at, length: 0), lead, stop)
    }

    func dictate(_ words: String) {
        guard let textView, let now = spoken, NSMaxRange(now.range) <= storage.length else { return }
        let line = paragraphKind(at: now.range.location)
        let own = lineAttributes(line.kind, indent: line.indent, checked: line.checked)
        let value = NSMutableAttributedString()
        if !words.isEmpty {
            let text = words.replacingOccurrences(of: "\n", with: " ")
            value.append(NSAttributedString(string: now.lead, attributes: own))
            value.append(NSAttributedString(string: text, attributes: now.lead == "\n" ? typing(for: .body, indent: 0, checked: false) : own))
        }
        applying = true
        storage.replaceCharacters(in: now.range, with: value)
        let range = NSRange(location: now.range.location, length: value.length)
        spoken?.range = range
        normalize(range)
        textView.selectedRange = NSRange(location: min(NSMaxRange(range), storage.length), length: 0)
        applying = false
        notify(typing: true)
        textView.scrollRangeToVisible(textView.selectedRange)
    }

    func endDictation() { spoken = nil }
}
