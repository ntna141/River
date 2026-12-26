import Foundation

enum XMLEvent {
    case start(String, [String: String])
    case text(String)
    case end(String)
}

final class XMLEvents: NSObject, XMLParserDelegate {
    private let skipped: Set<String>
    private let handle: (XMLEvent) -> Bool
    private var depth = 0

    private init(skipping skipped: Set<String>, handle: @escaping (XMLEvent) -> Bool) {
        self.skipped = skipped
        self.handle = handle
    }

    static func read(_ data: Data, skipping skipped: Set<String> = [], handle: (XMLEvent) -> Bool) {
        withoutActuallyEscaping(handle) { handle in
            autoreleasepool {
                let events = XMLEvents(skipping: skipped, handle: handle)
                let parser = XMLParser(data: data)
                parser.shouldProcessNamespaces = true
                parser.delegate = events
                parser.parse()
                parser.delegate = nil
            }
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]
    ) {
        if depth > 0 || skipped.contains(name) {
            depth += 1
        } else {
            send(.start(name, attributes), to: parser)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if depth == 0 { send(.text(text), to: parser) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if depth > 0 {
            depth -= 1
        } else {
            send(.end(name), to: parser)
        }
    }

    private func send(_ event: XMLEvent, to parser: XMLParser) {
        if !handle(event) { parser.abortParsing() }
    }
}
