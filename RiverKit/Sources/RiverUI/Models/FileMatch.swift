public struct FileMatch: Equatable, Sendable {
    public let page: Int
    let query: String

    init(page: Int, query: String) {
        self.page = page
        self.query = query
    }
}
