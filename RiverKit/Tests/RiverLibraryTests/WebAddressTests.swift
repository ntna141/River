import Foundation
import Testing
@testable import RiverLibrary

@Suite struct WebAddressTests {
    @Test(arguments: [
        ("https://example.com/a?b=c#d", "https://example.com/a?b=c#d"),
        ("  http://example.com\n", "http://example.com"),
        ("example.com", "https://example.com"),
        ("arxiv.org/abs/1706.03762", "https://arxiv.org/abs/1706.03762"),
        ("HTTPS://Example.com/Path", "HTTPS://Example.com/Path"),
        ("Read this https://example.com/a later", "https://example.com/a"),
    ]) func findsTheLink(typed: String, expected: String) {
        #expect(WebAddress.url(from: typed)?.absoluteString == expected)
    }

    @Test(arguments: [
        "", "   ", "hello", "hello world", "file:///etc/hosts", "ftp://example.com", "javascript:alert(1)", "someone@example.com",
        "https://user:pass@example.com", "https://", "example.", ".com", "a..b",
    ]) func refusesAnythingElse(typed: String) {
        #expect(WebAddress.url(from: typed) == nil)
    }
}
