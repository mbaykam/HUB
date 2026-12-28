import SwiftUI
import UIKit
import HubNative

/// What the buttons around a note need to know about its text.
@MainActor
final class HubNoteTools: ObservableObject {
    struct Style: Equatable {
        var kind = HubNoteLineKind.body
        var bold = false, italic = false, strike = false
    }

    struct Picture: Equatable {
        let drawn: Bool
        /// How much of the page's width it takes.
        let part: CGFloat
    }

    @Published var editing = false
    @Published var drawing = false
    /// The row with the text styles is open.
    @Published var styling = false
    @Published private(set) var style = Style()
    @Published private(set) var picture: Picture?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    weak var editor: HubNoteEditorCoordinator?

    func show(_ history: HubNoteHistory) {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
    }

    func show(style: Style) { if self.style != style { self.style = style } }
    func show(picture: Picture?) { if self.picture != picture { self.picture = picture } }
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

/// Under the note, and above the keyboard while writing. One row with what is
/// used most; the text styles open as rows above it and show what is on, and a
/// chosen picture brings its own.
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
            if let picture = tools.picture {
                pictureRow(picture)
            } else {
                if tools.styling { styleRows.transition(.opacity) }
                mainRow
            }
        }
        .buttonStyle(.hub)
        .foregroundStyle(HubWorkspacePalette.icon)
        .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea(.container, edges: .bottom))
        .animation(.easeOut(duration: 0.18), value: tools.styling)
        .animation(.easeOut(duration: 0.18), value: tools.picture == nil)
    }

    private func icon(_ name: String, on: Bool = false) -> some View {
        Image(systemName: name).font(.title3).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(on ? HubWorkspacePalette.accent : HubWorkspacePalette.icon)
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
    }

    // MARK: What is used most

    private var mainRow: some View {
        HStack(spacing: 0) {
            Button {
                if !tools.styling { tools.editor?.startWriting() }
                tools.styling.toggle()
            } label: { icon("textformat", on: tools.styling) }
                .accessibilityLabel(tools.styling ? "Hide text styles" : "Text style")
                .accessibilityIdentifier("hub.note.styles")
            Button { tools.editor?.startWriting(); tools.editor?.toggleChecklist() } label: { icon("checklist", on: tools.editing && tools.style.kind == .checklist) }
                .accessibilityLabel("Checklist")
                .accessibilityIdentifier("hub.note.checklist")
            Menu {
                Button { insert { $0.pickPhotos() } } label: { Label("Choose Photo", systemImage: "photo.on.rectangle") }
                Button { insert { $0.takePhoto() } } label: { Label("Take Photo", systemImage: "camera") }
                Button { insert { $0.scan() } } label: { Label("Scan Documents", systemImage: "doc.viewfinder") }
            } label: { icon("photo") }
                .accessibilityLabel("Add a picture")
                .accessibilityIdentifier("hub.note.photo")
            Button { insert { $0.startDrawing() } } label: { icon("scribble.variable") }
                .accessibilityLabel("Draw")
                .accessibilityIdentifier("hub.note.draw")
            Button { insert { $0.presentTable(rows: [["", ""], ["", ""]], replacing: nil) } } label: { icon("tablecells") }
                .accessibilityLabel("Table")
            microphone.frame(maxWidth: .infinity)
            if tools.editing {
                Button { tools.styling = false; tools.editor?.textView?.resignFirstResponder() } label: { icon("keyboard.chevron.compact.down") }
                    .accessibilityLabel("Hide keyboard")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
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

    // MARK: Text styles

    private var styleRows: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    kind("Title", .title, .system(size: 22, weight: .bold))
                    kind("Heading", .heading, .system(size: 19, weight: .bold))
                    kind("Subheading", .subheading, .system(size: 17, weight: .semibold))
                    kind("Body", .body, .system(size: 17))
                    kind("Quote", .quote, .system(size: 17).italic())
                    kind("Mono", .monospaced, .system(size: 16, design: .monospaced))
                }
                .padding(.horizontal, 20)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            HStack(spacing: 0) {
                mark("bold", "Bold", on: tools.style.bold, .hubBold)
                mark("italic", "Italic", on: tools.style.italic, .hubItalic)
                mark("strikethrough", "Strikethrough", on: tools.style.strike, .hubStrike)
                list("list.bullet", "Bulleted List", .bullet)
                Button { write(tools.style.kind == .dashed ? .body : .dashed) } label: { dashes(on: tools.style.kind == .dashed) }
                    .accessibilityLabel("Dashed List")
                    .accessibilityAddTraits(tools.style.kind == .dashed ? .isSelected : [])
                list("list.number", "Numbered List", .numbered)
                Button { tools.editor?.shiftIndent(-1) } label: { icon("decrease.indent") }.accessibilityLabel("Outdent")
                Button { tools.editor?.shiftIndent(1) } label: { icon("increase.indent") }.accessibilityLabel("Indent")
            }
            .padding(.horizontal, 10)
            HubHairline().padding(.horizontal, 20)
        }
    }

    private func kind(_ title: LocalizedStringKey, _ kind: HubNoteLineKind, _ font: Font) -> some View {
        Button { write(kind) } label: {
            Text(title).font(font).foregroundStyle(tools.style.kind == kind ? HubWorkspacePalette.accent : Color.primary)
                .frame(minHeight: 48).contentShape(Rectangle())
        }
        .accessibilityAddTraits(tools.style.kind == kind ? .isSelected : [])
    }

    private func list(_ name: String, _ title: LocalizedStringKey, _ kind: HubNoteLineKind) -> some View {
        // Pressed again, the list ends.
        Button { write(tools.style.kind == kind ? .body : kind) } label: { icon(name, on: tools.style.kind == kind) }
            .accessibilityLabel(title)
            .accessibilityAddTraits(tools.style.kind == kind ? .isSelected : [])
    }

    /// The system's symbol for it looks just like the one with dots.
    private func dashes(on: Bool) -> some View {
        VStack(spacing: 4.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Capsule().frame(width: 8, height: 2.4)
                    Capsule().frame(width: 10, height: 1.4).opacity(0.5)
                }
            }
        }
        .foregroundStyle(on ? HubWorkspacePalette.accent : HubWorkspacePalette.icon)
        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
    }

    private func mark(_ name: String, _ title: LocalizedStringKey, on: Bool, _ key: NSAttributedString.Key) -> some View {
        Button { tools.editor?.toggleInline(key) } label: { icon(name, on: on) }
            .accessibilityLabel(title)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func write(_ kind: HubNoteLineKind) {
        tools.editor?.startWriting()
        tools.editor?.setKind(kind)
    }

    // MARK: A chosen picture

    private func pictureRow(_ picture: HubNoteTools.Picture) -> some View {
        HStack(spacing: 0) {
            size("Small", 1.0 / 3, picture)
            size("Medium", 0.6, picture)
            size("Full", 1, picture)
            Button { tools.editor?.drawOnChosen() } label: { icon("scribble.variable") }
                .accessibilityLabel(picture.drawn ? "Go on drawing" : "Draw on it")
                .accessibilityIdentifier("hub.note.picture.draw")
            Button { tools.editor?.openChosen() } label: { icon("arrow.up.left.and.arrow.down.right") }.accessibilityLabel("Open the picture")
            Button { tools.editor?.removeChosen() } label: { icon("trash") }.accessibilityLabel("Remove the picture")
            Button { tools.editor?.choose(nil) } label: { icon("checkmark") }.accessibilityLabel("Done with the picture")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private func size(_ title: LocalizedStringKey, _ part: CGFloat, _ picture: HubNoteTools.Picture) -> some View {
        let on = abs(picture.part - part) < 0.03
        return Button { tools.editor?.sizeChosen(part) } label: {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(on ? HubWorkspacePalette.accent : Color.primary)
                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 48).contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func insert(_ work: (HubNoteEditorCoordinator) -> Void) {
        guard let editor = tools.editor else { return }
        tools.styling = false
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

    func undo() {
        if let sketch { sketch.undo(); return }
        if let step = history.undo() { show(step) }
    }

    func redo() {
        if let sketch { sketch.redo(); return }
        if let step = history.redo() { show(step) }
    }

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
