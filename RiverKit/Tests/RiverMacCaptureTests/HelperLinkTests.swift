import CoreGraphics
import Foundation
import RiverHelperLink
import Testing

@Suite struct HelperLinkTests {
    @Test func frameRoundTripsSplitChunks() throws {
        let first = try HelperFrame.encode(HelperCommand.showFrame(HelperRect(CGRect(x: 10, y: 20, width: 300, height: 400))))
        let second = try HelperFrame.encode(HelperCommand.finishFrame)
        var combined = Data()
        combined.append(first)
        combined.append(second)

        var buffer = Data()
        var decoded: [HelperCommand] = []
        for byte in combined {
            buffer.append(byte)
            if let payload = HelperFrame.take(from: &buffer) {
                decoded.append(try JSONDecoder().decode(HelperCommand.self, from: payload))
            }
        }
        #expect(decoded == [
            .showFrame(HelperRect(CGRect(x: 10, y: 20, width: 300, height: 400))),
            .finishFrame,
        ])
        #expect(buffer.isEmpty)
    }

    @Test func serverAndClientExchangeCommandsAndEventsOverUnixSocket() async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-helper-\(UUID().uuidString.prefix(8)).sock")
        let (connectedStream, connected) = AsyncStream.makeStream(of: Void.self)
        let (disconnectedStream, disconnected) = AsyncStream.makeStream(of: Void.self)
        let (eventStream, events) = AsyncStream.makeStream(of: HelperEvent.self)
        let (commandStream, commands) = AsyncStream.makeStream(of: HelperCommand.self)

        let server = HelperServer(
            socket: socket,
            onConnect: { connected.yield(()) },
            onDisconnect: { disconnected.yield(()) },
            onEvent: { events.yield($0) }
        )
        try await server.start()

        let client = HelperClient(
            socket: socket,
            onCommand: { commands.yield($0) }
        )
        await client.connect()

        var connectedIterator = connectedStream.makeAsyncIterator()
        _ = await connectedIterator.next()

        let expectedCommand = HelperCommand.showPopup(HelperRect(CGRect(x: 5, y: 15, width: 800, height: 600)), .caught)
        await server.send(expectedCommand)

        var commandIterator = commandStream.makeAsyncIterator()
        let receivedCommand = await commandIterator.next()
        #expect(receivedCommand == expectedCommand)

        let requestID = UUID()
        await server.send(.selectRegion(requestID: requestID))
        #expect(await commandIterator.next() == .selectRegion(requestID: requestID))

        for tip in [HelperTip.selectAgain, nil] {
            await server.send(.showTip(tip))
            #expect(await commandIterator.next() == .showTip(tip))
        }

        await client.send(.regionSelected(requestID: requestID, rect: HelperRect(CGRect(x: 10, y: 20, width: 300, height: 200))))

        var eventIterator = eventStream.makeAsyncIterator()
        let receivedEvent = await eventIterator.next()
        #expect(receivedEvent == .regionSelected(requestID: requestID, rect: HelperRect(CGRect(x: 10, y: 20, width: 300, height: 200))))

        await client.disconnect()
        var disconnectedIterator = disconnectedStream.makeAsyncIterator()
        _ = await disconnectedIterator.next()
        await server.stop()
    }

    @Test func messagesArriveInTheOrderTheyWereSent() async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-order-\(UUID().uuidString.prefix(8)).sock")
        let (connectedStream, connected) = AsyncStream.makeStream(of: Void.self)
        let (eventStream, events) = AsyncStream.makeStream(of: HelperEvent.self)
        let (commandStream, commands) = AsyncStream.makeStream(of: HelperCommand.self)

        let server = HelperServer(socket: socket, onConnect: { connected.yield(()) }, onEvent: { events.yield($0) })
        try await server.start()
        let client = HelperClient(socket: socket, onCommand: { commands.yield($0) })
        await client.connect()
        for await _ in connectedStream { break }

        let queries = (0..<200).map { "q-\($0)" }
        for query in queries {
            client.enqueue(.notchSearch(requestID: UUID(), query: query, tag: nil, origin: nil, limit: 30))
        }
        var gotQueries: [String] = []
        for await event in eventStream {
            if case .notchSearch(_, let query, _, _, _) = event { gotQueries.append(query) }
            if gotQueries.count == queries.count { break }
        }
        #expect(gotQueries == queries)

        let ids = (0..<200).map { _ in UUID() }
        for id in ids {
            server.enqueue(.notchSearchResults(requestID: id, matches: [], isSearchingMeaning: false))
        }
        var gotIDs: [UUID] = []
        for await command in commandStream {
            if case .notchSearchResults(let id, _, _) = command { gotIDs.append(id) }
            if gotIDs.count == ids.count { break }
        }
        #expect(gotIDs == ids)

        await client.disconnect()
        await server.stop()
    }

    @Test func notchSearchAndNotePayloadsRoundTrip() throws {
        let requestID = UUID()
        let entry = HelperEntry(
            id: "item-1",
            link: URL(string: "https://example.com"),
            from: "Safari · 12:00",
            day: "12:00",
            app: "Safari",
            appID: "com.apple.Safari",
            pictureFileID: nil,
            pictureAspect: nil,
            kind: "link",
            title: "Design Notes",
            excerpt: "Notch panel with matches and similar rows",
            tags: ["Safari", "design"],
            isSnippet: true,
            topics: ["design"],
            isPinned: false
        )
        let command = HelperCommand.notchSearchResults(requestID: requestID, matches: [entry], isSearchingMeaning: true)
        var buffer = try HelperFrame.encode(command)
        let payload = try #require(HelperFrame.take(from: &buffer))
        let decoded = try JSONDecoder().decode(HelperCommand.self, from: payload)
        #expect(decoded == command)

        let imported = HelperCommand.notchImported(requestID: requestID, HelperImport(saved: 1, duplicates: 2, failure: "Could not add plan.pdf"))
        var importBuffer = try HelperFrame.encode(imported)
        let importPayload = try #require(HelperFrame.take(from: &importBuffer))
        #expect(try JSONDecoder().decode(HelperCommand.self, from: importPayload) == imported)

        let changes: [HelperChange] = [
            .pin(itemID: "a", isPinned: false), .movePin(itemID: "a", afterID: nil, beforeID: "b"), .tag(itemIDs: ["a", "b"], tag: "work"),
            .untag(itemIDs: ["a"], tag: "work"), .delete(itemIDs: ["a"]), .restore(itemIDs: ["a"]), .copyText(itemID: "a"),
            .copyImage(fileID: "picture"),
        ]
        let events: [HelperEvent] = [
            .notchSearch(requestID: requestID, query: "notch", tag: "work", origin: nil, limit: 30),
            .openSearch(query: "", tag: nil, origin: "example.com"), .press(.note),
            .notchImport(requestID: requestID, paths: ["/tmp/plan.pdf"], tags: ["work"]),
        ]
        for event in events + changes.map({ .notchChange(requestID: requestID, $0) }) {
            var eventBuffer = try HelperFrame.encode(event)
            let eventPayload = try #require(HelperFrame.take(from: &eventBuffer))
            let decodedEvent = try JSONDecoder().decode(HelperEvent.self, from: eventPayload)
            #expect(decodedEvent == event)
        }
    }
}
