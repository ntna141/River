#if os(macOS)
import Foundation
import Testing
@testable import RiverCLI

@Suite struct CLISkillTests {
    private let files = FileManager.default

    private func withHome(_ body: (_ home: URL, _ skill: URL, _ link: URL) throws -> Void) throws {
        let home = files.temporaryDirectory.appendingPathComponent("river-skill-\(UUID().uuidString)")
        defer { try? files.removeItem(at: home) }
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        try body(home, home.appendingPathComponent(".agents/skills/river/SKILL.md"), home.appendingPathComponent(".claude/skills/river"))
    }

    private func write(_ text: String, to file: URL) throws {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func theSharedFolderIsUsedWithoutClaude() throws {
        try withHome { home, skill, _ in
            try CLISkill.install(in: home)
            #expect(try String(contentsOf: skill, encoding: .utf8) == CLISkill.text)
            #expect(try files.contentsOfDirectory(atPath: home.path) == [".agents"])
            try CLISkill.remove(from: home)
            #expect(try files.contentsOfDirectory(atPath: home.appendingPathComponent(".agents/skills").path).isEmpty)
        }
    }

    @Test func claudeReadsTheSameSkill() throws {
        try withHome { home, skill, link in
            try write("other", to: home.appendingPathComponent(".claude/skills/other/SKILL.md"))
            try CLISkill.install(in: home)
            try write(CLISkill.text + "older", to: skill)
            try CLISkill.install(in: home)
            #expect(try String(contentsOf: link.appendingPathComponent("SKILL.md"), encoding: .utf8) == CLISkill.text)
            try CLISkill.remove(from: home)
            #expect(try files.contentsOfDirectory(atPath: link.deletingLastPathComponent().path) == ["other"])
            #expect(!files.fileExists(atPath: skill.path))
        }
    }

    @Test func foldersThatAreAlreadyLinkedWork() throws {
        try withHome { home, skill, link in
            try write("other", to: home.appendingPathComponent(".agents/skills/other/SKILL.md"))
            try files.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
            try files.createSymbolicLink(
                at: link.deletingLastPathComponent(), withDestinationURL: home.appendingPathComponent(".agents/skills")
            )
            try CLISkill.install(in: home)
            try CLISkill.install(in: home)
            #expect(files.fileExists(atPath: link.appendingPathComponent("SKILL.md").path))
            try CLISkill.remove(from: home)
            #expect(try files.contentsOfDirectory(atPath: home.appendingPathComponent(".agents/skills").path) == ["other"])
        }
    }

    @Test func skillsTheUserWroteAreKept() throws {
        try withHome { home, skill, link in
            let claude = link.appendingPathComponent("SKILL.md")
            try write("mine", to: claude)
            #expect(throws: OwnedFile.Failure.taken) { try CLISkill.install(in: home) }
            #expect(try String(contentsOf: skill, encoding: .utf8) == CLISkill.text)
            try CLISkill.remove(from: home)
            #expect(try String(contentsOf: claude, encoding: .utf8) == "mine")

            try write("also mine", to: skill)
            #expect(throws: OwnedFile.Failure.taken) { try CLISkill.install(in: home) }
            try CLISkill.remove(from: home)
            #expect(try String(contentsOf: skill, encoding: .utf8) == "also mine")
        }
    }

    @Test func theSkillFollowsTheFormat() throws {
        let lines = CLISkill.text.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines[0] == "---" && lines[1] == "name: river" && lines[3] == "---")
        let description = try #require(lines[2].wholeMatch(of: #/description: (.+)/#)).1
        #expect(description.count <= 1024 && !description.contains(": "))
        #expect(!CLISkill.text.contains("Claude"))
    }
}
#endif
