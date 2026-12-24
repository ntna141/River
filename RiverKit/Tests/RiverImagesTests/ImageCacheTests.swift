import CoreGraphics
import Testing
@testable import RiverImages

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct ImageCacheTests {
    actor Fetches {
        private(set) var total = 0
        private(set) var running = 0
        private(set) var most = 0

        func begin() {
            total += 1
            running += 1
            most = max(most, running)
        }

        func end() {
            running -= 1
        }
    }

    #if os(iOS)
    static let activeLimit = 80 * 1024 * 1024
    static let idleLimit = 12 * 1024 * 1024
    #else
    static let activeLimit = 40 * 1024 * 1024
    static let idleLimit = 8 * 1024 * 1024
    #endif

    init() {
        ImageCache.clear()
    }

    @Test func memoryStaysWithinItsLimits() async throws {
        let picture = try image(width: 1000, height: 500)
        for index in 0..<120 {
            _ = await ImageCache.load("memory-\(index)", maxSide: 1000) { picture }
            #expect(ImageCache.heldBytes <= Self.activeLimit)
        }
        #expect(ImageCache.image(for: "memory-119", maxSide: 1000) != nil)
        #expect(ImageCache.image(for: "memory-0", maxSide: 1000) == nil)
        ImageCache.trimToIdle()
        #expect(ImageCache.heldBytes <= Self.idleLimit)
        ImageCache.clear()
        #expect(ImageCache.heldBytes == 0)
    }

    @Test func oneImageAskedForManyTimesIsFetchedOnce() async throws {
        let picture = try image()
        let fetches = Fetches()
        let loads = (0..<20).map { _ in
            Task {
                await ImageCache.load("shared", maxSide: 40) {
                    await fetches.begin()
                    try? await Task.sleep(for: .milliseconds(50))
                    await fetches.end()
                    return picture
                }
            }
        }
        for load in loads {
            #expect(await load.value != nil)
        }
        #expect(await fetches.total == 1)
    }

    @Test func onlyAFewImagesAreFetchedAtOnce() async throws {
        let picture = try image()
        let fetches = Fetches()
        let loads = (0..<24).map { index in
            Task {
                await ImageCache.load("busy-\(index)", maxSide: 40) {
                    await fetches.begin()
                    try? await Task.sleep(for: .milliseconds(10))
                    await fetches.end()
                    return picture
                }
            }
        }
        for load in loads {
            #expect(await load.value != nil)
        }
        #expect(await fetches.total == 24)
        #expect(await fetches.most <= 4)
    }

    @Test func sizesAreKeptApart() async throws {
        let picture = try image()
        _ = await ImageCache.load("sized", maxSide: 40) { picture }
        #expect(ImageCache.hasImage(for: "sized", maxSide: 40))
        #expect(!ImageCache.hasImage(for: "sized", maxSide: 80))
    }

    @Test func aFailedFetchIsTriedAgain() async throws {
        let picture = try image()
        #expect(await ImageCache.load("flaky", maxSide: 40) { nil } == nil)
        #expect(await ImageCache.load("flaky", maxSide: 40) { picture } != nil)
    }

    @Test func clearingKeepsLoadsThatAreRunning() async throws {
        let picture = try image()
        let fetches = Fetches()
        let load = Task {
            await ImageCache.load("running", maxSide: 40) {
                await fetches.begin()
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return nil }
                return picture
            }
        }
        while await fetches.total == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        ImageCache.clear()
        #expect(await load.value != nil)
    }
}
