#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Observation
import WebKit

extension MarkdownEditor {
    @MainActor @Observable
    public final class Controller {
        public struct Place: Sendable {
            let isInTitle: Bool
            let anchor: Int
            let head: Int
            let top: Double
        }

        public enum Block: String, Sendable {
            case title, subhead, numbered, quote, table, code, image, divider, formula
        }

        public enum TableAction: String, Sendable {
            case addRow = "add-row"
            case addColumn = "add-col"
            case alignLeft = "align-left"
            case alignCenter = "align-center"
            case alignRight = "align-right"
            case deleteRow = "delete-row"
            case deleteColumn = "delete-col"
            case delete
        }

        @ObservationIgnored weak var view: EditorWebView?
        public let canPickImages: Bool
        public internal(set) var isInTable = false
        public internal(set) var isMenuOpen = false

        public init(canPickImages: Bool = true) {
            self.canPickImages = canPickImages
        }

        public struct FindQuery: Equatable {
            public var text = ""
            public var matchCase = false
            public var wholeWord = false

            public init() {}
        }

        public func find(_ query: FindQuery, step: Int, refresh: Bool, result: @escaping (Int, Int) -> Void) {
            view?.callAsyncJavaScript(
                "return river.find(query, step, refresh, options)",
                arguments: [
                    "query": query.text, "step": step, "refresh": refresh,
                    "options": ["matchCase": query.matchCase, "wholeWord": query.wholeWord],
                ], in: nil, in: .page
            ) { response in
                guard case .success(let value) = response, let counts = value as? [Int], counts.count == 2 else { return }
                result(counts[0], counts[1])
            }
        }

        public func endFind() {
            #if os(macOS)
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.call("river.endFind()")
            #else
            find(FindQuery(), step: 0, refresh: false) { _, _ in }
            #endif
        }

        #if !os(macOS)
        public func endEditing() {
            view?.endEditing(true)
        }
        #endif

        public func keepOpen() {
            EditorPool.shared.keep(self)
        }

        public func place() async -> Place? {
            guard let view else { return nil }
            let script = """
                const field = document.getElementById("title")
                const inTitle = document.activeElement === field
                const selection = river.view.state.selection.main
                return {
                    inTitle,
                    anchor: inTitle ? field.selectionStart : selection.anchor,
                    head: inTitle ? field.selectionEnd : selection.head,
                    top: window.scrollY,
                }
                """
            let found = try? await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            guard let values = found as? [String: Any],
                  let isInTitle = values["inTitle"] as? Bool,
                  let anchor = values["anchor"] as? Int,
                  let head = values["head"] as? Int,
                  let top = values["top"] as? Double
            else { return nil }
            return Place(isInTitle: isInTitle, anchor: anchor, head: head, top: top)
        }

        #if os(macOS)
        public func revealText() async -> CGRect? {
            guard let view, let content = view.window?.contentView else { return nil }
            let script = """
                const measure = () => {
                    const words = document.createTreeWalker(river.view.contentDOM, NodeFilter.SHOW_TEXT)
                    const range = document.createRange()
                    let box = null
                    while (words.nextNode()) {
                        if (!words.currentNode.data.trim()) continue
                        range.selectNodeContents(words.currentNode)
                        for (const { left, top, right, bottom } of range.getClientRects()) {
                            box = box ? {
                                left: Math.min(box.left, left), top: Math.min(box.top, top),
                                right: Math.max(box.right, right), bottom: Math.max(box.bottom, bottom),
                            } : { left, top, right, bottom }
                        }
                    }
                    return box
                }
                const found = measure()
                if (!found) return null
                window.scrollTo(0, Math.max(0, window.scrollY + found.top - window.innerHeight * 0.4))
                const { left, top, right, bottom } = measure()
                const shown = Math.min(bottom, window.innerHeight * 0.6)
                return shown > top ? [left, top, right - left, shown - top] : [left, top, right - left, bottom - top]
                """
            let found = try? await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            guard let sides = found as? [Double], sides.count == 4 else { return nil }
            var place = view.convert(CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]), to: content)
            if !content.isFlipped {
                place.origin.y = content.bounds.height - place.maxY
            }
            return place
        }
        #endif

        public func focus(at place: Place) {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.becomeFirstResponder()
            #endif
            let script = """
                if (place.inTitle) {
                    const field = document.getElementById("title")
                    field.focus({ preventScroll: true })
                    field.setSelectionRange(Math.min(place.anchor, field.value.length), Math.min(place.head, field.value.length))
                } else {
                    const length = river.view.state.doc.length
                    river.focus(false)
                    river.view.dispatch({ selection: { anchor: Math.min(place.anchor, length), head: Math.min(place.head, length) } })
                }
                window.scrollTo(0, place.top)
                """
            view.call(script, ["place": ["inTitle": place.isInTitle, "anchor": place.anchor, "head": place.head, "top": place.top]])
        }

        public func focus() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.recordCaret(top: 0, bottom: 40, scrollY: 0)
            view.becomeFirstResponder()
            #endif
            view.call("river.focus(true)")
        }

        public func focusEnd() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            let height = view.scrollView.contentSize.height
            let scrollY = view.scrollView.contentOffset.y
            view.recordCaret(top: max(0, height - 140 - scrollY), bottom: max(20, height - 110 - scrollY), scrollY: scrollY)
            view.becomeFirstResponder()
            #endif
            view.call("river.focus(false); river.view.dispatch({ selection: { anchor: river.view.state.doc.length }, scrollIntoView: true })")
        }

        public func focusTitle() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.recordCaret(top: 0, bottom: 48, scrollY: 0)
            view.becomeFirstResponder()
            #endif
            view.call("river.focusTitle()")
        }

        public func wrap(_ mark: String) {
            view?.call("river.wrap(mark)", ["mark": mark])
        }

        public func color(_ kind: String, _ color: String) {
            view?.call("river.color(kind, color)", ["kind": kind, "color": color])
        }

        public func link() {
            view?.call("river.link()")
        }

        public func prefix(_ mark: String) {
            view?.call("river.prefix(mark)", ["mark": mark])
        }

        public func insert(_ block: Block) {
            guard let view else { return }
            view.callAsyncJavaScript(
                "return river.insert(name)", arguments: ["name": block.rawValue], in: nil, in: .page
            ) { [weak view] _ in
                #if !os(macOS)
                if block != .image {
                    view?.becomeFirstResponder()
                }
                #endif
            }
        }

        public func changeTable(_ action: TableAction) {
            view?.call("river.table(action)", ["action": action.rawValue])
        }

        func show(isInTable: Bool, isMenuOpen: Bool) {
            if self.isInTable != isInTable {
                self.isInTable = isInTable
            }
            if self.isMenuOpen != isMenuOpen {
                self.isMenuOpen = isMenuOpen
            }
        }
    }
}
