import AppKit
import SwiftUI

struct MarkdownEditor: NSViewRepresentable {
    @MainActor
    final class Controller {
        fileprivate weak var view: NSTextView?

        func wrap(_ mark: String) {
            edit { picked in
                (mark + picked + mark, NSRange(location: mark.utf16.count, length: picked.utf16.count))
            }
        }

        func link() {
            edit { picked in
                ("[\(picked)](url)", NSRange(location: picked.utf16.count + 3, length: 3))
            }
        }

        func prefix(_ mark: String) {
            guard let view else { return }
            let text = view.string as NSString
            let range = text.lineRange(for: view.selectedRange())
            let block = text.substring(with: range)
            let endsLine = block.hasSuffix("\n")
            let lines = (endsLine ? String(block.dropLast()) : block).split(separator: "\n", omittingEmptySubsequences: false)
            let isHeading = mark.hasPrefix("#")
            let marked = lines.allSatisfy { $0.hasPrefix(mark) }
            let changed = lines.map { line -> String in
                if marked {
                    return String(line.dropFirst(mark.count))
                }
                let bare = isHeading ? line.drop { $0 == "#" }.drop { $0 == " " } : line
                return mark + bare
            }
            .joined(separator: "\n")
            replace(
                range, with: changed + (endsLine ? "\n" : ""),
                selecting: NSRange(location: range.location, length: (changed as NSString).length)
            )
        }

        private func edit(_ change: (String) -> (String, NSRange)) {
            guard let view else { return }
            let range = view.selectedRange()
            let (text, picked) = change((view.string as NSString).substring(with: range))
            replace(range, with: text, selecting: NSRange(location: range.location + picked.location, length: picked.length))
        }

        private func replace(_ range: NSRange, with text: String, selecting: NSRange) {
            guard let view, view.shouldChangeText(in: range, replacementString: text) else { return }
            view.replaceCharacters(in: range, with: text)
            view.didChangeText()
            view.setSelectedRange(selecting)
            view.window?.makeFirstResponder(view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var pictures: [String: NSImage] = [:]
        var width: CGFloat = 660

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? PictureTextView else { return }
            if !view.hasMarkedText() {
                restyle(view)
            }
            text.wrappedValue = view.string
            view.invalidateIntrinsicContentSize()
        }

        func restyle(_ view: PictureTextView) {
            guard let storage = view.textStorage else { return }
            view.pictures = MarkdownStyle.apply(to: storage, pictures: pictures, width: width)
            view.typingAttributes = MarkdownStyle.base
            view.needsDisplay = true
        }
    }

    @Binding var text: String
    let pictures: [String: NSImage]
    let controller: Controller

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> PictureTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        let view = PictureTextView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isRichText = false
        view.drawsBackground = false
        view.allowsUndo = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.insertionPointColor = Palette.inkColor
        view.typingAttributes = MarkdownStyle.base
        view.string = text
        context.coordinator.pictures = pictures
        context.coordinator.restyle(view)
        controller.view = view
        return view
    }

    func updateNSView(_ view: PictureTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.text = $text
        let hasNewPictures = Set(coordinator.pictures.keys) != Set(pictures.keys)
        coordinator.pictures = pictures
        if view.string != text {
            let caret = view.selectedRange().location
            view.string = text
            coordinator.restyle(view)
            view.setSelectedRange(NSRange(location: min(caret, (text as NSString).length), length: 0))
        } else if hasNewPictures {
            coordinator.restyle(view)
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: PictureTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = view.textContainer, let layout = view.layoutManager
        else { return nil }
        if context.coordinator.width != width {
            context.coordinator.width = width
            context.coordinator.restyle(view)
        }
        container.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(ceil(layout.usedRect(for: container).height), 28) + 2)
    }
}

final class PictureTextView: NSTextView {
    var pictures: [MarkdownStyle.Picture] = []

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager else { return }
        let length = (string as NSString).length
        for picture in pictures where NSMaxRange(picture.range) <= length {
            let glyphs = layoutManager.glyphRange(forCharacterRange: picture.range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let line = layoutManager.lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let frame = NSRect(
                x: textContainerOrigin.x + line.minX, y: textContainerOrigin.y + line.maxY + 8,
                width: picture.size.width, height: picture.size.height
            )
            guard frame.intersects(dirtyRect) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).addClip()
            picture.image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

@MainActor
enum MarkdownStyle {
    struct Picture {
        let range: NSRange
        let image: NSImage
        let size: CGSize
    }

    private static let picture = try! NSRegularExpression(pattern: #"^!\[.*?\]\((\S+?)(?:\s+".*")?\)$"#)
    private static let bold = try! NSRegularExpression(pattern: #"\*\*(?=\S)(.+?)(?<=\S)\*\*"#)
    private static let italic = try! NSRegularExpression(pattern: #"(?<![\*\w])\*(?=[^\s\*])([^\*\n]+?)(?<=[^\s\*])\*(?![\*\w])"#)
    private static let code = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let link = try! NSRegularExpression(pattern: #"\[[^\]\n]+\](\([^)\n]+\))"#)

    static var base: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 7
        return [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: Palette.bodyColor, .paragraphStyle: paragraph]
    }

    @discardableResult
    static func apply(to storage: NSTextStorage, pictures: [String: NSImage] = [:], width: CGFloat = 660) -> [Picture] {
        var shown: [Picture] = []
        let text = storage.string as NSString
        let whole = NSRange(location: 0, length: text.length)
        let mono = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        storage.beginEditing()
        storage.setAttributes(base, range: whole)

        var inCode = false
        var location = 0
        while location < text.length {
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            let line = text.substring(with: range)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let indent = line.utf16.prefix { $0 == 32 || $0 == 9 }.count
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                storage.addAttributes([.font: mono, .foregroundColor: Palette.grayColor], range: range)
            } else if inCode {
                storage.addAttribute(.font, value: mono, range: range)
            } else if let level = heading(trimmed) {
                let size: CGFloat = [28, 21, 18][min(level, 3) - 1]
                storage.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: Palette.inkColor], range: range)
                storage.addAttribute(.foregroundColor, value: Palette.grayColor, range: NSRange(location: range.location + indent, length: level))
            } else if trimmed.hasPrefix(">") {
                storage.addAttribute(.foregroundColor, value: Palette.inkColor, range: range)
                storage.addAttribute(.foregroundColor, value: Palette.grayColor, range: NSRange(location: range.location + indent, length: 1))
            } else if trimmed.hasPrefix("![") {
                storage.addAttributes([.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Palette.grayColor], range: range)
                if let image = name(ofPicture: trimmed).flatMap({ pictures[$0] }), image.size.width > 0 {
                    let scale = min(1, width / image.size.width, 460 / image.size.height)
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.paragraphSpacing = size.height + 18
                    storage.addAttribute(.paragraphStyle, value: paragraph, range: range)
                    shown.append(Picture(range: range, image: image, size: size))
                }
            }
        }

        for match in bold.matches(in: storage.string, range: whole) {
            convert(storage, match.range, to: .boldFontMask)
            storage.addAttribute(.foregroundColor, value: Palette.inkColor, range: match.range)
        }
        for match in italic.matches(in: storage.string, range: whole) {
            convert(storage, match.range, to: .italicFontMask)
        }
        for match in code.matches(in: storage.string, range: whole) {
            storage.addAttributes([.font: mono, .backgroundColor: Palette.chipColor], range: match.range)
        }
        for match in link.matches(in: storage.string, range: whole) {
            storage.addAttribute(.foregroundColor, value: Palette.grayColor, range: match.range(at: 1))
        }
        storage.endEditing()
        return shown
    }

    private static func name(ofPicture line: String) -> String? {
        let whole = NSRange(location: 0, length: (line as NSString).length)
        return picture.firstMatch(in: line, range: whole).map { (line as NSString).substring(with: $0.range(at: 1)) }
    }

    private static func heading(_ line: String) -> Int? {
        let marks = line.prefix { $0 == "#" }.count
        return (1...6).contains(marks) && line.dropFirst(marks).first == " " ? marks : nil
    }

    private static func convert(_ storage: NSTextStorage, _ range: NSRange, to trait: NSFontTraitMask) {
        storage.enumerateAttribute(.font, in: range) { font, run, _ in
            if let font = font as? NSFont {
                storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: run)
            }
        }
    }
}
