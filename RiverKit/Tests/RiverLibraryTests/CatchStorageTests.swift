import Foundation
import Testing
@testable import RiverLibrary

@Suite struct CatchStorageTests {
    @Test func anItemIsFoundByItsWindowTitleAndApp() async throws {
        try await withLibrary { library, _ in
            let source = Item.Source.app(name: "Safari", bundleID: "com.apple.Safari", window: "TAP Air Portugal", url: nil)
            let caught = try await library.add("Continue to payment", source: source)
            _ = try await library.add("portugal trip packing list")

            #expect(try await library.search("TAP Air").map(\.id) == [caught])
            #expect(try await library.search("safari").map(\.id) == [caught])
            #expect(try await library.search("payment").map(\.id) == [caught])
        }
    }

    @Test func anItemAndItsFileAreSavedTogether() async throws {
        try await withLibrary { library, directory in
            let picture = try source(in: directory, "pixels")
            let (item, file) = try await library.add(
                "page text", tags: ["x.com"], attaching: Attachment(name: "Chrome.png", type: "public.png", contents: picture)
            )
            #expect(try await library.item(item).text == "page text")
            #expect(try await library.files(of: item).map(\.id) == [file])
        }
    }
}
