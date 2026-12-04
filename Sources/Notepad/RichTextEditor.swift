import AppKit
import Combine
import SwiftUI

@MainActor
final class RichTextEditorState: ObservableObject {
    @Published private(set) var isBoldActive = false
    @Published private(set) var isItalicActive = false
    @Published private(set) var isStrikethroughActive = false
    @Published private(set) var isBulletListActive = false
    @Published private(set) var isUnderlineActive = false
    weak var textView: NSTextView?
    var persistChanges: (() -> Void)?

    func refreshActiveStyles() {
        guard let textView else { return }
        let range = textView.selectedRange()
        isBoldActive = selectionHasFontTrait(.boldFontMask, range: range, in: textView)
        isItalicActive = selectionHasFontTrait(.italicFontMask, range: range, in: textView)
        isStrikethroughActive = selectionHasStyle(.strikethroughStyle, range: range, in: textView)
        isBulletListActive = paragraphRanges(for: range, in: textView).allSatisfy { hasBulletMarker(in: $0, text: textView.string as NSString) }
        isUnderlineActive = selectionHasStyle(.underlineStyle, range: range, in: textView)
    }

    private func selectionHasFontTrait(_ trait: NSFontTraitMask, range: NSRange, in textView: NSTextView) -> Bool {
        guard range.length > 0, let storage = textView.textStorage else {
            let font = (textView.typingAttributes[.font] as? NSFont) ?? textView.font ?? QuicknoteTypography.font(size: 15)
            return NSFontManager.shared.traits(of: font).contains(trait)
        }
        guard NSMaxRange(range) <= storage.length else { return false }
        var allStyled = true
        storage.enumerateAttribute(.font, in: range) { value, _, stop in
            let font = (value as? NSFont) ?? QuicknoteTypography.font(size: 15)
            if !NSFontManager.shared.traits(of: font).contains(trait) {
                allStyled = false
                stop.pointee = true
            }
        }
        return allStyled
    }

    private func styleValue(_ key: NSAttributedString.Key, in attributes: [NSAttributedString.Key: Any]) -> Int {
        if let number = attributes[key] as? NSNumber { return number.intValue }
        if let value = attributes[key] as? Int { return value }
        return 0
    }

    private func selectionHasStyle(_ key: NSAttributedString.Key, range: NSRange, in textView: NSTextView) -> Bool {
        guard range.length > 0, let storage = textView.textStorage else {
            return styleValue(key, in: textView.typingAttributes) != 0
        }
        guard NSMaxRange(range) <= storage.length else { return false }
        var allStyled = true
        storage.enumerateAttribute(key, in: range) { value, _, stop in
            let active: Bool
            if let value {
                active = styleValue(key, in: [key: value]) != 0
            } else {
                active = false
            }
            if !active {
                allStyled = false
                stop.pointee = true
            }
        }
        return allStyled
    }

    func focus() {
        guard let textView else { return }
        DispatchQueue.main.async { [weak textView] in
            guard let textView, let window = textView.window else { return }
            window.makeFirstResponder(textView)
        }
    }

    func toggleFontTrait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let attributes = textView.typingAttributes
        let baseFont = (attributes[.font] as? NSFont) ?? textView.font ?? QuicknoteTypography.font(size: 15)
        let shouldEnable = !selectionHasFontTrait(trait, range: range, in: textView)

        if range.length == 0 {
            var updated = attributes
            updated[.font] = shouldEnable
                ? NSFontManager.shared.convert(baseFont, toHaveTrait: trait)
                : NSFontManager.shared.convert(baseFont, toNotHaveTrait: trait)
            textView.typingAttributes = updated
        } else if let storage = textView.textStorage {
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
                let font = (value as? NSFont) ?? baseFont
                let updatedFont = shouldEnable
                    ? NSFontManager.shared.convert(font, toHaveTrait: trait)
                    : NSFontManager.shared.convert(font, toNotHaveTrait: trait)
                storage.addAttribute(.font, value: updatedFont, range: subrange)
            }
            storage.endEditing()
        }
        persistChanges?()
        refreshActiveStyles()
        refocus(textView)
    }

    func toggleBulletList() {
        guard let textView, let storage = textView.textStorage else { return }
        let source = textView.string as NSString
        let selection = textView.selectedRange()
        let ranges = paragraphRanges(for: selection, in: textView)
        guard !ranges.isEmpty else { return }

        let removeMarkers = ranges.allSatisfy { hasBulletMarker(in: $0, text: source) }
        var changes: [(location: Int, delta: Int)] = []

        storage.beginEditing()
        for paragraph in ranges.reversed() {
            let hasMarker = hasBulletMarker(in: paragraph, text: source)
            if removeMarkers && hasMarker {
                storage.deleteCharacters(in: NSRange(location: paragraph.location, length: 2))
                changes.append((paragraph.location, -2))
            } else if !removeMarkers && !hasMarker {
                let attributes = paragraph.location < storage.length
                    ? storage.attributes(at: paragraph.location, effectiveRange: nil)
                    : textView.typingAttributes
                storage.insert(NSAttributedString(string: "• ", attributes: attributes), at: paragraph.location)
                changes.append((paragraph.location, 2))
            }
        }
        storage.endEditing()

        let oldEnd = NSMaxRange(selection)
        if selection.length == 0 {
            let shift = changes.filter { $0.location <= selection.location }.reduce(0) { $0 + $1.delta }
            textView.setSelectedRange(NSRange(location: max(0, selection.location + shift), length: 0))
        } else {
            let startShift = changes.filter { $0.location < selection.location }.reduce(0) { $0 + $1.delta }
            let endShift = changes.filter { $0.location < oldEnd }.reduce(0) { $0 + $1.delta }
            let newLocation = max(0, selection.location + startShift)
            let newEnd = max(newLocation, oldEnd + endShift)
            textView.setSelectedRange(NSRange(location: newLocation, length: newEnd - newLocation))
        }

        persistChanges?()
        refreshActiveStyles()
        refocus(textView)
    }

    private func paragraphRanges(for selection: NSRange, in textView: NSTextView) -> [NSRange] {
        let source = textView.string as NSString
        if source.length == 0 { return [NSRange(location: 0, length: 0)] }

        var cursor = min(selection.location, source.length)
        if selection.length > 0 && cursor == source.length { cursor = max(0, cursor - 1) }
        var start = 0
        var end = 0
        var contentsEnd = 0
        source.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
        var ranges = [NSRange(location: start, length: end - start)]

        let selectionEnd = min(NSMaxRange(selection), source.length)
        while selection.length > 0 && end < selectionEnd {
            let next = end
            source.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: next, length: 0))
            if end <= next { break }
            ranges.append(NSRange(location: start, length: end - start))
        }
        return ranges
    }

    private func hasBulletMarker(in paragraph: NSRange, text: NSString) -> Bool {
        guard paragraph.length >= 2 else { return false }
        return text.substring(with: NSRange(location: paragraph.location, length: 2)) == "• "
    }

    func toggleUnderline() {
        toggleStyle(.underlineStyle)
    }

    func toggleStrikethrough() {
        toggleStyle(.strikethroughStyle)
    }

    private func toggleStyle(_ key: NSAttributedString.Key) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let isActive = selectionHasStyle(key, range: range, in: textView)
        let newValue: Any? = isActive ? nil : NSNumber(value: NSUnderlineStyle.single.rawValue)

        if range.length == 0 {
            var updated = textView.typingAttributes
            updated[key] = newValue
            textView.typingAttributes = updated
        } else if let storage = textView.textStorage {
            if let newValue {
                storage.addAttribute(key, value: newValue, range: range)
            } else {
                storage.removeAttribute(key, range: range)
            }
        }
        persistChanges?()
        refreshActiveStyles()
        refocus(textView)
    }

    private func currentAttributes(for range: NSRange, in textView: NSTextView) -> [NSAttributedString.Key: Any] {
        if range.length > 0, range.location < textView.string.utf16.count {
            return textView.attributedString().attributes(at: range.location, effectiveRange: nil)
        }
        return textView.typingAttributes
    }

    private func font(at location: Int, in textView: NSTextView) -> NSFont? {
        guard location >= 0, location < textView.string.utf16.count else { return nil }
        return textView.attributedString().attribute(.font, at: location, effectiveRange: nil) as? NSFont
    }

    private func refocus(_ textView: NSTextView) {
        DispatchQueue.main.async { [weak textView] in
            guard let textView else { return }
            textView.window?.makeFirstResponder(textView)
        }
    }
}

struct RichTextFormattingToolbar: View {
    @ObservedObject var state: RichTextEditorState
    var compactSpacing = false

    var body: some View {
        HStack(spacing: 6) {
            formatButton("B", name: "Bold", isActive: state.isBoldActive, weight: .bold) {
                state.toggleFontTrait(.boldFontMask)
            }
            formatButton("I", name: "Italic", isActive: state.isItalicActive, italic: true) {
                state.toggleFontTrait(.italicFontMask)
            }
            formatButton("U̲", name: "Underline", isActive: state.isUnderlineActive) {
                state.toggleUnderline()
            }
            formatButton("", name: "Bullet list", isActive: state.isBulletListActive, systemImage: "list.bullet") {
                state.toggleBulletList()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compactSpacing ? 14 : 8)
        .padding(.vertical, compactSpacing ? 0 : 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Text formatting")
    }

    private func formatButton(
        _ title: String,
        name: String,
        isActive: Bool,
        weight: Font.Weight = .medium,
        italic: Bool = false,
        systemImage: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isActive ? Color(white: 0.22) : Color.clear)
                    .frame(width: 35, height: 20)
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isActive ? Color.gray.opacity(0.48) : Color.gray.opacity(0.24), lineWidth: 0.8)
                    .frame(width: 35, height: 20)
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isActive ? Color.white.opacity(0.92) : Color.white.opacity(0.66))
                } else {
                    Text(title)
                        .font(italic ? Font.custom("Inter", size: 12).weight(weight).italic() : Font.custom("Inter", size: 12).weight(weight))
                        .foregroundStyle(isActive ? Color.white.opacity(0.92) : Color.white.opacity(0.66))
                }
            }
            .frame(width: 46, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(isActive ? "On" : "Off")
    }
}

private enum QuicknoteTypography {
    static func font(size: CGFloat) -> NSFont {
        NSFontManager.shared.font(withFamily: "Inter", traits: [], weight: 5, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .regular)
    }

    static let textColor = NSColor(calibratedRed: 200.0 / 255.0, green: 199.0 / 255.0, blue: 208.0 / 255.0, alpha: 1)
}

private final class QuicknoteTextView: NSTextView {
    var defaultFontSize: CGFloat = 14

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        let source = string as NSString
        let selection = selectedRange()
        let cursor = min(selection.location, source.length)
        var paragraphStart = 0
        var paragraphEnd = 0
        var contentsEnd = 0
        source.getParagraphStart(
            &paragraphStart,
            end: &paragraphEnd,
            contentsEnd: &contentsEnd,
            for: NSRange(location: cursor, length: 0)
        )
        let contents = source.substring(
            with: NSRange(location: paragraphStart, length: max(0, contentsEnd - paragraphStart))
        )
        guard contents.hasPrefix("• ") else {
            super.insertNewline(sender)
            return
        }

        let itemText = String(contents.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        if itemText.isEmpty && selection.length == 0 {
            textStorage?.deleteCharacters(in: NSRange(location: paragraphStart, length: 2))
            let adjustedLocation = selection.location >= paragraphStart + 2
                ? selection.location - 2
                : paragraphStart
            setSelectedRange(NSRange(location: adjustedLocation, length: 0))
            super.insertNewline(sender)
            return
        }

        super.insertNewline(sender)
        insertText(
            NSAttributedString(string: "• ", attributes: typingAttributes),
            replacementRange: selectedRange()
        )
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let pasted = attributedText(from: pasteboard) {
            insertText(normalizeText(pasted), replacementRange: selectedRange())
        } else if let text = pasteboard.string(forType: .string) {
            insertText(text, replacementRange: selectedRange())
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.charactersIgnoringModifiers?.lowercased() == "v",
           modifiers.contains([.command, .shift]),
           !modifiers.contains(.option) {
            pastePlainText()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func pastePlainText() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        insertText(text, replacementRange: selectedRange())
    }

    private func attributedText(from pasteboard: NSPasteboard) -> NSAttributedString? {
        if let data = pasteboard.data(forType: .rtf),
           let text = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
           ) {
            return text
        }
        if let data = pasteboard.data(forType: .html),
           let text = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html],
                documentAttributes: nil
           ) {
            return text
        }
        return nil
    }

    func normalizeText(_ source: NSAttributedString) -> NSAttributedString {
        let normalized = NSMutableAttributedString(string: source.string)
        let range = NSRange(location: 0, length: source.length)
        source.enumerateAttributes(in: range) { attributes, range, _ in
            let sourceFont = attributes[.font] as? NSFont
            let traits = sourceFont.map { NSFontManager.shared.traits(of: $0) } ?? []
            var font = QuicknoteTypography.font(size: defaultFontSize)
            if traits.contains(.boldFontMask) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            if traits.contains(.italicFontMask) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }

            var normalizedAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: QuicknoteTypography.textColor
            ]
            if let underline = attributes[.underlineStyle] {
                normalizedAttributes[.underlineStyle] = underline
            }
            if let strikethrough = attributes[.strikethroughStyle] {
                normalizedAttributes[.strikethroughStyle] = strikethrough
            }
            normalized.addAttributes(normalizedAttributes, range: range)
        }
        return normalized
    }
}

struct RichTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var richTextData: Data
    let state: RichTextEditorState
    let defaultFontSize: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.contentView.drawsBackground = false

        let textView = QuicknoteTextView(frame: .zero)
        scrollView.documentView = textView
        textView.defaultFontSize = defaultFontSize
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isFieldEditor = false
        textView.allowsUndo = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.drawsBackground = false
        textView.font = QuicknoteTypography.font(size: defaultFontSize)
        textView.textColor = QuicknoteTypography.textColor
        textView.insertionPointColor = NSColor(red: 57.0 / 255.0, green: 131.0 / 255.0, blue: 244.0 / 255.0, alpha: 1)
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.typingAttributes = [
            .font: QuicknoteTypography.font(size: defaultFontSize),
            .foregroundColor: QuicknoteTypography.textColor
        ]

        restoreContent(into: textView)
        scrollView.documentView = textView
        state.textView = textView
        installPersistenceCallback(for: textView, coordinator: context.coordinator)
        state.refreshActiveStyles()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        state.textView = textView
        installPersistenceCallback(for: textView, coordinator: context.coordinator)
        if textView.string != text {
            restoreContent(into: textView)
        }
    }

    private func restoreContent(into textView: NSTextView) {
        if !richTextData.isEmpty,
           let restored = try? NSAttributedString(
            data: richTextData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
           ),
           restored.string == text {
            if let quicknoteTextView = textView as? QuicknoteTextView {
                textView.textStorage?.setAttributedString(quicknoteTextView.normalizeText(restored))
            } else {
                textView.textStorage?.setAttributedString(restored)
            }
        } else {
            textView.string = text
            textView.typingAttributes = [
                .font: QuicknoteTypography.font(size: defaultFontSize),
                .foregroundColor: QuicknoteTypography.textColor
            ]
        }
    }

    private func installPersistenceCallback(for textView: NSTextView, coordinator: Coordinator) {
        state.persistChanges = { [weak textView, weak coordinator] in
            guard let textView, let coordinator else { return }
            coordinator.persist(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var parent: RichTextEditor

        init(_ parent: RichTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            persist(textView)
            parent.state.refreshActiveStyles()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            parent.state.refreshActiveStyles()
        }

        func persist(_ textView: NSTextView) {
            parent.text = textView.string
            guard let storage = textView.textStorage else { return }
            let range = NSRange(location: 0, length: storage.length)
            parent.richTextData = storage.rtf(
                from: range,
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            ) ?? Data()
        }
    }
}
