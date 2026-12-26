#if os(macOS)
import CoreGraphics
import Testing
@testable import RiverMacCapture

@Suite struct RegionCaptureTests {
    @Test func singleDisplaySliceUsesDisplayLocalCoordinates() {
        let displays: [(id: CGDirectDisplayID, frame: CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1512, height: 982)),
            (2, CGRect(x: 1512, y: -200, width: 2560, height: 1440)),
        ]
        let rect = CGRect(x: 1612, y: 100, width: 500, height: 300)
        let slices = RegionCapture.slices(for: rect, in: displays)
        #expect(slices == [
            RegionCapture.DisplaySlice(
                displayID: 2,
                sourceRect: CGRect(x: 100, y: 300, width: 500, height: 300),
                offset: CGRect(x: 0, y: 0, width: 500, height: 300)
            ),
        ])
    }

    @Test func selectionSpanningTwoDisplaysSplitsIntoAdjacentSlices() {
        let displays: [(id: CGDirectDisplayID, frame: CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1512, height: 982)),
            (2, CGRect(x: 1512, y: 0, width: 2560, height: 1440)),
        ]
        let rect = CGRect(x: 1400, y: 200, width: 400, height: 300)
        let slices = RegionCapture.slices(for: rect, in: displays)
        #expect(slices == [
            RegionCapture.DisplaySlice(
                displayID: 1,
                sourceRect: CGRect(x: 1400, y: 200, width: 112, height: 300),
                offset: CGRect(x: 0, y: 0, width: 112, height: 300)
            ),
            RegionCapture.DisplaySlice(
                displayID: 2,
                sourceRect: CGRect(x: 0, y: 200, width: 288, height: 300),
                offset: CGRect(x: 112, y: 0, width: 288, height: 300)
            ),
        ])
    }

    @Test func negativeOriginDisplayAbovePrimaryMapsCoordinatesCleanly() {
        let displays: [(id: CGDirectDisplayID, frame: CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1512, height: 982)),
            (2, CGRect(x: 0, y: -1080, width: 1920, height: 1080)),
        ]
        let rect = CGRect(x: 100, y: -418, width: 300, height: 200)
        let slices = RegionCapture.slices(for: rect, in: displays)
        #expect(slices == [
            RegionCapture.DisplaySlice(
                displayID: 2,
                sourceRect: CGRect(x: 100, y: 662, width: 300, height: 200),
                offset: CGRect(x: 0, y: 0, width: 300, height: 200)
            ),
        ])
    }

    @Test func emptyOrOutOfBoundsSelectionsProduceNoSlices() {
        let displays: [(id: CGDirectDisplayID, frame: CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1512, height: 982)),
        ]
        #expect(RegionCapture.slices(for: .zero, in: displays).isEmpty)
        #expect(RegionCapture.slices(for: CGRect(x: 2000, y: 100, width: 100, height: 100), in: displays).isEmpty)
    }
}
#endif
