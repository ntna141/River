#if os(macOS)
enum CLITag {
    static func names(_ tags: some Sequence<String>) throws -> [String] {
        try tags.map {
            let name = $0.hasPrefix("#") ? String($0.dropFirst()) : $0
            guard !CLIOutput.line(name).isEmpty else { throw CLIFailure.usage("A tag is empty.") }
            return name
        }
    }
}
#endif
