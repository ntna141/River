import Foundation
import RiverCore

struct PageBlock: Sendable, Equatable {
    enum Kind: Sendable, CaseIterable {
        case text, heading, link, image
    }

    let kind: Kind
    let text: String
    let onScreen: Bool
    let links: Int
    let linkShare: Float
    let nesting: Int
    let regions: [String]
}

enum PageBlocks {
    static let inlineRoles: Set<String> = ["AXStaticText", "AXLink", "AXListMarker", "AXImage"]
    static let inlineGroups: Set<String> = [
        "AXSuperscriptStyleGroup", "AXSubscriptStyleGroup", "AXEmphasisStyleGroup", "AXStrongStyleGroup",
        "AXCodeStyleGroup", "AXDeleteStyleGroup", "AXInsertStyleGroup", "AXMarkStyleGroup", "AXTimeGroup",
    ]
    static let controls: Set<String> = [
        "AXButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXComboBox",
        "AXMenuButton", "AXSlider", "AXDisclosureTriangle", "AXIncrementor", "AXTabGroup", "AXTab", "AXMenuItem",
    ]
    static let regions = [
        "LandmarkMain", "DocumentArticle", "LandmarkNavigation", "LandmarkBanner", "LandmarkContentInfo",
        "LandmarkComplementary", "LandmarkSearch", "LandmarkForm", "LandmarkRegion", "ContentList", "Table",
        "ApplicationDialog", "List", "DefinitionList",
    ]
    static let chromeHint = "To get missing image descriptions, open the context menu."
    static func blocks(in page: PageNode, view: CGRect) -> [PageBlock] {
        var builder = Builder(view: view)
        builder.walk(page, under: [])
        return builder.blocks
    }

    private struct Builder {
        let view: CGRect
        var blocks: [PageBlock] = []

        func isInline(_ node: PageNode) -> Bool {
            let subrole = node.subrole ?? ""
            let plainGroup = node.role == "AXGroup" && (subrole.isEmpty || inlineGroups.contains(subrole)) && (node.text ?? "").isEmpty
            return (inlineRoles.contains(node.role) || plainGroup) && node.children.allSatisfy(isInline)
        }

        mutating func walk(_ node: PageNode, under containers: [PageNode]) {
            if node.role == "AXHeading" {
                return add([node], .heading, under: containers)
            }
            if controls.contains(node.role) {
                return
            }
            if inlineRoles.contains(node.role), isInline(node) {
                return add([node], node.role == "AXLink" ? .link : node.role == "AXImage" ? .image : .text, under: containers)
            }
            let inside = containers + [node]
            var run: [PageNode] = []
            for child in node.read {
                if isInline(child) {
                    run.append(child)
                } else {
                    finish(&run, under: inside)
                    walk(child, under: inside)
                }
            }
            finish(&run, under: inside)
        }

        mutating func finish(_ run: inout [PageNode], under containers: [PageNode]) {
            if run.contains(where: { $0.role == "AXStaticText" || $0.role == "AXListMarker" }) {
                add(run, .text, under: containers)
            } else {
                for member in run {
                    walk(member, under: containers)
                }
            }
            run = []
        }

        mutating func add(_ members: [PageNode], _ kind: PageBlock.Kind, under containers: [PageNode]) {
            let text = members.flatMap(words(in:)).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !text.isEmpty else { return }
            var links = 0
            var bounds = CGRect.null
            func look(_ node: PageNode) {
                links += node.role == "AXLink" ? 1 : 0
                if let frame = node.frame, frame.width > 1, frame.height > 1 {
                    bounds = bounds.union(frame)
                }
                node.children.forEach(look)
            }
            members.forEach(look)
            let onScreen = !bounds.isNull && bounds.minX < view.maxX && bounds.maxX > view.minX && bounds.minY < view.maxY && bounds.maxY > view.minY
            let share = min(Double(members.reduce(0) { $0 + linkText($1) }) / Double(text.unicodeScalars.count), 1)
            blocks.append(PageBlock(
                kind: kind, text: text, onScreen: onScreen, links: links,
                linkShare: Float((share * 100).rounded(.toNearestOrEven) / 100),
                nesting: containers.count, regions: containers.reversed().compactMap(region)
            ))
        }

        func linkText(_ node: PageNode) -> Int {
            node.role == "AXLink"
                ? words(in: node).joined(separator: " ").unicodeScalars.count
                : node.children.reduce(0) { $0 + linkText($1) }
        }

        func words(in node: PageNode) -> [String] {
            let own = words(of: node)
            return (own.isEmpty ? [] : [own]) + node.children.flatMap(words(in:))
        }

        func words(of node: PageNode) -> String {
            let text = (node.text ?? "").replacingOccurrences(of: chromeHint, with: "")
            switch node.role {
            case "AXStaticText":
                return text
            case "AXImage":
                let description = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return !description.contains(" ") && (description.contains("/") || description.contains(".")) ? "" : description
            case "AXLink" where node.children.isEmpty:
                return node.text ?? ""
            default:
                return ""
            }
        }

        func region(_ node: PageNode) -> String? {
            let subrole = node.subrole ?? ""
            let declared = ["AXLandmark", "AXDocument", "AXApplication"].contains(where: subrole.hasPrefix)
            guard declared || ["AXList", "AXTable", "AXWebArea"].contains(node.role) else { return nil }
            return String((subrole.isEmpty ? node.role : subrole).dropFirst(2))
        }
    }
}
