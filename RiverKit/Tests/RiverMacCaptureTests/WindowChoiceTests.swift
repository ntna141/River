#if os(macOS)
import CoreGraphics
import Testing
@testable import RiverMacCapture

struct WindowChoiceTests {
    private typealias Window = WindowCapture.CandidateWindow
    private let chrome: pid_t = 10
    private let other: pid_t = 20

    @Test func fullScreenChromePicksThePageNotTheTabStrip() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 0, y: 0, width: 1512, height: 33)),
            Window(id: 2, pid: chrome, frame: CGRect(x: 0, y: 33, width: 1512, height: 41)),
            Window(id: 3, pid: chrome, frame: CGRect(x: 0, y: 74, width: 1512, height: 47)),
            Window(id: 4, pid: chrome, frame: CGRect(x: 0, y: 121, width: 1512, height: 861)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 4)
    }

    @Test func fullScreenChromePicksThePageNotTheToolbarShownOverIt() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 135, y: 59, width: 1064, height: 89)),
            Window(id: 2, pid: chrome, frame: CGRect(x: 0, y: 33, width: 1512, height: 124)),
            Window(id: 3, pid: chrome, frame: CGRect(x: 0, y: 33, width: 1512, height: 41)),
            Window(id: 4, pid: chrome, frame: CGRect(x: 0, y: 74, width: 1512, height: 47)),
            Window(id: 5, pid: chrome, frame: CGRect(x: 0, y: 121, width: 1512, height: 861)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 5)
    }

    @Test func aShortWindowOnItsOwnIsStillCaught() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 200, y: 100, width: 900, height: 150)),
            Window(id: 2, pid: chrome, frame: CGRect(x: 0, y: 33, width: 1512, height: 949)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 1)
    }

    @Test func aSmallerWindowInFrontWinsOverABiggerOneBehind() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 100, y: 100, width: 800, height: 600)),
            Window(id: 2, pid: chrome, frame: CGRect(x: 0, y: 0, width: 1512, height: 982)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 1)
    }

    @Test func aDialogInFrontIsCaught() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 600, y: 300, width: 260, height: 400)),
            Window(id: 2, pid: chrome, frame: CGRect(x: 0, y: 0, width: 1512, height: 982)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 1)
    }

    @Test func windowsOfOtherAppsAndOverlaysAreSkipped() {
        let windows = [
            Window(id: 1, pid: other, frame: CGRect(x: 0, y: 0, width: 400, height: 300)),
            Window(id: 2, pid: chrome, layer: 25, frame: CGRect(x: 0, y: 0, width: 400, height: 300)),
            Window(id: 3, pid: chrome, alpha: 0, frame: CGRect(x: 0, y: 0, width: 400, height: 300)),
            Window(id: 4, pid: chrome, frame: CGRect(x: 0, y: 0, width: 900, height: 700)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 4)
    }

    @Test func onlyTheFrontGroupOfTheAppCounts() {
        let windows = [
            Window(id: 1, pid: chrome, frame: CGRect(x: 0, y: 0, width: 1512, height: 41)),
            Window(id: 2, pid: other, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            Window(id: 3, pid: chrome, frame: CGRect(x: 0, y: 0, width: 1512, height: 900)),
        ]
        #expect(WindowCapture.choose(from: windows, pid: chrome)?.id == 1)
    }

    @Test func noWindowOfTheAppMeansNothing() {
        let windows = [Window(id: 1, pid: other, frame: CGRect(x: 0, y: 0, width: 800, height: 600))]
        #expect(WindowCapture.choose(from: windows, pid: chrome) == nil)
    }
}
#endif
