import Foundation
import Testing

@testable import TerminalKit

@Suite struct ShellEnvironmentTests {
    @Test func parsesEnvironmentAfterMarkerAndIgnoresShellNoise() {
        let raw = "welcome banner\nA=noise\n\(ShellEnvironment.marker)\nPATH=/a:/b\0MULTI=line1\nline2\0EQ=a=b\0"
        let variables = ShellEnvironment.parse(Data(raw.utf8))
        #expect(variables == ["PATH": "/a:/b", "MULTI": "line1\nline2", "EQ": "a=b"])
    }

    @Test func missingMarkerYieldsNil() {
        #expect(ShellEnvironment.parse(Data("PATH=/a\0".utf8)) == nil)
    }

    @Test func locatesExecutablesOnPath() {
        let environment = ShellEnvironment(variables: ["PATH": "/nonexistent:/bin"])
        #expect(environment.locate("sh")?.path == "/bin/sh")
        #expect(environment.locate("definitely-not-a-tool") == nil)
    }

    @Test func capturesRealLoginShellEnvironment() async {
        let environment = await ShellEnvironment.capture()
        #expect(environment.variables["PATH"]?.isEmpty == false)
    }
}
