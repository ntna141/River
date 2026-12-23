import RiverUI
import Testing

@Suite struct TagNamesTests {
    @Test func tagMatchingRanksExactPrefixWordAndTypos() {
        let tags = ["reading-list", "speech-models", "design", "ai-tools", "dev"]
        #expect(TagNames.matching(tags, for: "") == tags)
        #expect(TagNames.matching(tags, for: "des") == ["design"])
        #expect(TagNames.matching(tags, for: "model") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "models speech") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "desgin") == ["design"])
        #expect(TagNames.matching(tags, for: "speach") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "zzz").isEmpty)
        #expect(TagNames.matching(["design-system", "my-design", "design"], for: "design") == ["design", "design-system", "my-design"])
    }
}
