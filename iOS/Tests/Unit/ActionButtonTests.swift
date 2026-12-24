import Testing
@testable import River

struct ActionButtonTests {
    @Test(arguments: ["iPhone16,1", "iPhone16,2", "iPhone17,5", "iPhone18,4", "iPhone19,2", "iPhone20,1"])
    func offersSetupOnPhonesWithTheButton(model: String) {
        #expect(ActionButton.isAvailable(on: model))
    }

    @Test(arguments: ["iPhone14,6", "iPhone15,4", "iPhone15,5", "iPhone19,4", "iPad16,3", "arm64", ""])
    func hidesSetupOnOtherDevices(model: String) {
        #expect(!ActionButton.isAvailable(on: model))
    }
}
