#if os(macOS)
import Foundation
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

@Suite struct CLIFilterTests {
    private static func noon(_ value: String) -> Date {
        CLIDate.period(value)!.start.addingTimeInterval(12 * 3600)
    }

    private func found(_ desk: Desk, _ filters: [String]) async throws -> Set<String> {
        var answers: [Set<String>] = []
        for start in [["list"], ["search", "leek"], ["search", "--exact", "LEEK"]] {
            let reply = await desk.command.reply(to: CLIRequest(arguments: start + filters))
            try #require(reply.status == 0, "\(reply.error)")
            answers.append(Set(reply.output.split(separator: "\n").filter { !$0.hasPrefix(" ") }.map { String($0.prefix(8)) }))
        }
        #expect(answers.allSatisfy { $0 == answers[0] }, "\(filters)")
        return answers[0]
    }

    @Test func everyFilterWorksTheSameEverywhere() async throws {
        try await withDesk { desk in
            func add(_ day: String, _ kind: Item.Kind, _ tags: Set<String> = [], _ link: String? = nil) async throws -> String {
                let source = link.map { Item.Source.link(URL(string: $0)!) }
                return CLIOutput.short(try await desk.library.add("leek \(day)", source: source, tags: tags, kind: kind, at: Self.noon(day)))
            }
            let soup = try await add("2026-11-30", .note, ["food", "soup"])
            let pie = try await add("2026-12-01", .doc, ["food"])
            let post = try await add("2026-12-23", .link, [], "https://www.x.com/a")
            let blog = try await add("2026-12-24", .link, ["soup"], "https://viet.substack.com/p")
            let all: Set = [soup, pie, post, blog]

            for (filters, expected) in [
                ([], all),
                (["--tag", "food"], [soup, pie]), (["--tag", "#Food", "--tag", "soup"], [soup]),
                (["--not-tag", "food"], [post, blog]), (["--tag", "soup", "--not-tag", "food"], [blog]),
                (["--untagged"], [post]),
                (["--kind", "note"], [soup]), (["--kind", "note", "--kind", "doc"], [soup, pie]),
                (["--source", "x.com"], [post]), (["--source", "https://www.X.com/other"], [post]),
                (["--source", "substack.com"], [blog]), (["--source", "stack.com"], []),
                (["--since", "2026-12-01"], [pie, post, blog]), (["--until", "2026-12-01"], [soup, pie]),
                (["--on", "2026-12-23"], [post]), (["--on", "2026-12"], [pie, post, blog]),
                (["--since", "2026-12-23", "--until", "2026-12-23"], [post]),
                (["--since", "2026-12", "--kind", "link", "--tag", "soup", "--source", "viet.substack.com"], [blog]),
            ] as [([String], Set<String>)] {
                #expect(try await found(desk, filters) == expected, "\(filters)")
            }

            let paged = await desk.run("list", "--kind", "link", "--limit", "1")
            #expect(paged.output.hasPrefix(blog))
            #expect(await desk.run("list", "--kind", "link", "--limit", "1", "--before", blog).output.hasPrefix(post))
            #expect(await desk.run("sources").output == "viet.substack.com (1)\nx.com (1)\n")
            #expect(await desk.run("search", "leek", "--limit", "2").error.contains("There may be more."))
        }
    }

    @Test func aMisspelledTagIsAnError() async throws {
        try await withDesk { desk in
            try await desk.library.add("leek", tags: ["food"], kind: .note)
            for command in [["list"], ["search", "leek"]] {
                let reply = await desk.command.reply(to: CLIRequest(arguments: command + ["--tag", "foood"]))
                #expect(reply.status == 1 && reply.error.contains("no tag called foood"))
            }
        }
    }

    @Test func exactSearchLooksEverywhere() async throws {
        try await withDesk { desk in
            let note = try await desk.library.add("It takes 190 ms, 100% of the time. ĐƯỜNG", kind: .note)
            let link = try await desk.library.add("", source: .link(URL(string: "https://x.com/a/status/42")!), kind: .link)
            let page = try await desk.library.add(
                kind: .picture,
                attaching: Attachment(name: "a.png", type: UTType.png.identifier, contents: try desk.image(), text: "one\ntwo_three FOUR")
            ).item
            for (phrase, id) in [
                ("190 ms, 100%", note), ("đường", note), ("status/42", link), ("two_three four", page),
            ] {
                let reply = await desk.run("search", "--exact", phrase)
                #expect(reply.output.hasPrefix(CLIOutput.short(id)), "\(phrase)")
                #expect(reply.output.split(separator: "\n").filter { !$0.hasPrefix(" ") }.count == 1)
            }
            #expect(await desk.run("search", "--exact", "190ms").output.isEmpty)
            #expect(await desk.run("search", "--exact", "two%three").output.isEmpty)
            try await desk.library.trash([note])
            #expect(await desk.run("search", "--exact", "190 ms").output.isEmpty)
        }
    }

    @Test func datesCoverWholeDaysMonthsAndYears() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let format = Date.ISO8601FormatStyle(timeZone: zone).year().month().day().time(includingFractionalSeconds: false)
        let now = try Date("2026-03-09T00:30:00-04:00", strategy: .iso8601)
        for (value, start, end) in [
            ("today", "2026-03-09T00:00:00", "2026-03-10T00:00:00"), ("Yesterday", "2026-03-08T00:00:00", "2026-03-09T00:00:00"),
            ("7d", "2026-03-02T00:00:00", "2026-03-03T00:00:00"), ("2026-12", "2026-12-01T00:00:00", "2027-01-01T00:00:00"),
            ("2024-02-29", "2024-02-29T00:00:00", "2024-03-01T00:00:00"), ("2026", "2026-01-01T00:00:00", "2027-01-01T00:00:00"),
        ] {
            let period = try #require(CLIDate.period(value, now: now, timeZone: zone), "\(value)")
            #expect(period.start.formatted(format) == start && period.end.formatted(format) == end, "\(value)")
        }
        for value in ["", "2026-02-30", "2026-13", "23-12-2026", "2026-1-1", "soon", "-7d", "7"] {
            #expect(CLIDate.period(value, now: now, timeZone: zone) == nil, "\(value)")
        }
    }

    @Test(arguments: [
        ["--since", "soon"], ["--since", "2026-12-02", "--until", "2026-12-01"], ["--tag", "#"], ["--source", " "], ["--kind", "song"], ["--on"],
    ])
    func unclearFiltersAreUsageErrors(_ filters: [String]) async throws {
        try await withDesk { desk in
            #expect(await desk.command.reply(to: CLIRequest(arguments: ["list"] + filters)).status == 2)
            #expect(await desk.command.reply(to: CLIRequest(arguments: ["search", "a"] + filters)).status == 2)
        }
    }
}
#endif
