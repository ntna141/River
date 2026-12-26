#if os(macOS)
import Foundation
import RiverLibrary

struct CLIArguments {
    private(set) var values: [String] = []
    private(set) var options: [String: [String]] = [:]
    private(set) var flags: Set<String> = []

    init(_ raw: ArraySlice<String>, options allowed: Set<String> = [], flags switches: Set<String> = []) throws {
        var rest = raw
        while let next = rest.popFirst() {
            if next == "--" {
                values += rest
                return
            }
            guard next.hasPrefix("--") else {
                values.append(next)
                continue
            }
            let name = String(next.dropFirst(2))
            if switches.contains(name) {
                flags.insert(name)
            } else if allowed.contains(name) {
                guard let value = rest.popFirst() else { throw CLIFailure.usage("\(next) needs a value.") }
                options[name, default: []].append(value)
            } else {
                throw CLIFailure.usage("\(next) is not an option here.")
            }
        }
    }

    func expect(_ count: ClosedRange<Int>, _ reason: String) throws {
        guard count.contains(values.count) else { throw CLIFailure.usage(reason) }
    }

    func option(_ name: String) -> String? {
        options[name]?.last
    }

    func number(_ name: String, or fallback: Int, from least: Int) throws -> Int {
        guard let value = option(name) else { return fallback }
        guard let number = Int(value), number >= least, number <= Int(Int32.max) else {
            throw CLIFailure.usage("--\(name) needs a number of \(least) or more.")
        }
        return number
    }

    func filter() throws -> ItemFilter {
        var filter = ItemFilter(tags: try tagNames("tag"), excludedTags: try tagNames("not-tag"))
        filter.isUntagged = flags.contains("untagged")
        filter.kinds = try (options["kind"] ?? []).map {
            guard let kind = Item.Kind(rawValue: $0) else { throw CLIFailure.usage("--kind is note, doc, file, link or picture.") }
            return kind
        }
        filter.site = try option("source").map(Self.site)
        let on = try period("on")
        filter.since = try period("since")?.start ?? on?.start
        filter.until = try period("until")?.end ?? on?.end
        if let since = filter.since, let until = filter.until, since >= until {
            throw CLIFailure.usage("--since is after --until.")
        }
        return filter
    }

    private func tagNames(_ option: String) throws -> [String] {
        try CLITag.names(options[option] ?? [])
    }

    private func period(_ name: String) throws -> DateInterval? {
        guard let value = option(name) else { return nil }
        guard let period = CLIDate.period(value) else {
            throw CLIFailure.usage("--\(name) needs a date like 2026-12-23, 2026-12, today, yesterday or 7d.")
        }
        return period
    }

    private static func site(_ value: String) throws -> String {
        var site = value.trimmingCharacters(in: .whitespaces).lowercased()
        if site.contains("://"), let host = URL(string: site)?.host(percentEncoded: false) { site = host }
        if site.hasPrefix("www.") { site.removeFirst(4) }
        guard !site.isEmpty else { throw CLIFailure.usage("--source needs a site or app.") }
        return site
    }
}
#endif
