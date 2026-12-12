import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct DelegationTests {
    @Test func theTitleIsTheFirstLineOfTheTaskItself() {
        #expect(Delegation.title(forTask: "\n  Add tests for area()\nand run them") == "Add tests for area()")
        let quoted =
            "Reference: the reply to \"x\"\n> quoted line\n\nPort the parser to Swift 6 strict concurrency mode"
        #expect(Delegation.title(forTask: quoted) == "Port the parser to Swift 6 strict concu…")
        #expect(Delegation.title(forTask: "> only a quote") == "Delegated task")
    }

    @Test func aRosterListsEachSessionBeforeTheOnesItDelegatedTo() {
        let nodes: [(id: String, parent: String?)] = [
            ("a", nil), ("b", nil), ("a1", "a"), ("orphan", "gone"), ("a1x", "a1"), ("a2", "a"), ("loop1", "loop2"),
            ("loop2", "loop1"),
        ]
        let listed = Delegation.tree(nodes).map { "\($0.id):\($0.depth)" }
        #expect(listed == ["a:0", "a1:1", "a1x:2", "a2:1", "b:0", "orphan:0", "loop1:0", "loop2:1"])
    }

    @Test func workTreesGoBesideTheProject() {
        let project = URL(fileURLWithPath: "/work/demo app")
        #expect(
            Delegation.worktreeDirectory(forProject: project, branch: "task/add-tests").path
                == "/work/demo app-worktrees/task-add-tests")
    }

    @Test func aResultNamesTheBranchTheFilesAndTheReply() {
        let summary = Delegation.resultSummary(
            childTitle: "Add tests", task: "Add tests for area()\nmore", reply: "Done.\n\nBoth pass.",
            changedFiles: ["M src/Shape.swift", "A Tests/ShapeTests.swift"], branch: "task/add-tests",
            worktreePath: "/work/demo-worktrees/task-add-tests")
        #expect(
            summary == """
                Result of the delegated session "Add tests"
                Task: Add tests for area()
                Branch: task/add-tests (work tree at /work/demo-worktrees/task-add-tests)
                Changed files (2):
                - M src/Shape.swift
                - A Tests/ShapeTests.swift

                Its final reply:
                > Done.
                >
                > Both pass.
                """)
        let empty = Delegation.resultSummary(
            childTitle: "T", task: nil, reply: " ", changedFiles: [], branch: nil, worktreePath: nil)
        #expect(
            empty == "Result of the delegated session \"T\"\nChanged files: none\n\nThe session left no final reply.")
        let many = Delegation.resultSummary(
            childTitle: "T", task: nil, reply: nil, changedFiles: (1...45).map { "M f\($0)" }, branch: "b",
            worktreePath: nil)
        #expect(many.contains("- … and 5 more"))
        #expect(!many.contains("f41"))
    }

    @Test func lineageSurvivesBeingSavedAndOldStateStillLoads() throws {
        let lineage = SessionLineage(
            parentTabID: UUID(), task: "t", worktreePath: "/w", branch: "b", baseBranch: "main")
        var session = WorkspaceState.Session(tabID: UUID(), claudeSessionID: UUID(), title: "S")
        session.lineage = lineage
        let decoded = try JSONDecoder().decode(WorkspaceState.Session.self, from: JSONEncoder().encode(session))
        #expect(decoded.lineage == lineage)
        let old = """
            {"tabID":"6F9619FF-8B86-D011-B42D-00C04FC964FF",
             "claudeSessionID":"6F9619FF-8B86-D011-B42D-00C04FC964FE","title":"S"}
            """
        #expect(try JSONDecoder().decode(WorkspaceState.Session.self, from: Data(old.utf8)).lineage == nil)
    }
}
