import Foundation
import Testing
@testable import RiverUI

@Suite struct FileMatchTests {
    private func found(_ query: String, in text: String) -> [String] {
        FileMatch(page: 0, query: query).ranges(in: text).map { (text as NSString).substring(with: $0) }
    }

    @Test func aPhraseIsFoundAcrossLinesAndInAnyCase() {
        #expect(found("pet deposit", in: "A Pet\nDeposit is due. The deposit covers pets.") == ["Pet\nDeposit"])
    }

    @Test func otherwiseTheLongerWordsAreFoundFromTheirStart() {
        #expect(found("how is rent paid", in: "Rental is paid monthly, however repaid rent counts.") == ["Rent", "paid", "rent"])
        #expect(found("ml", in: "HTML and ML") == ["ML"])
    }

    @Test func accentsAndSymbolsDoNotGetInTheWay() {
        #expect(found("resume", in: "My résumé") == ["résumé"])
        #expect(found("c++ (draft)", in: "A C draft") == ["C draft"])
        #expect(found("+*(", in: "anything") == [])
        #expect(found("", in: "anything") == [])
    }
}
