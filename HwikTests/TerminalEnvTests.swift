import XCTest
@testable import Hwik

final class TerminalEnvTests: XCTestCase {
    func testPicksTerminalSessionVariablesOnly() {
        let env = [
            "HERDR_PANE_ID": "3", "HERDR_SOCKET_PATH": "/tmp/s", "TMUX": "/tmp/tmux", "TMUX_PANE": "%1",
            "GHOSTTY_RESOURCES_DIR": "/x", "TERM": "xterm-ghostty", "TERM_PROGRAM": "herdr", "TERM_PROGRAM_VERSION": "1",
            "COLORTERM": "truecolor", "ITERM_SESSION_ID": "w0", "ZELLIJ": "0",
            "PATH": "/usr/bin", "HOME": "/Users/x", "LANG": "ko_KR.UTF-8", "TERMINFO_DIRS": "/y", "SSH_AUTH_SOCK": "/z",
        ]
        XCTAssertEqual(TerminalEnv.inherited(in: env), [
            "COLORTERM", "GHOSTTY_RESOURCES_DIR", "HERDR_PANE_ID", "HERDR_SOCKET_PATH", "ITERM_SESSION_ID",
            "TERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TMUX", "TMUX_PANE", "ZELLIJ",
        ])
    }

    func testScrubRemovesFromProcessEnvironment() {
        setenv("HERDR_HWIK_TEST", "1", 1)
        XCTAssertTrue(TerminalEnv.scrub().contains("HERDR_HWIK_TEST"))
        XCTAssertNil(ProcessInfo.processInfo.environment["HERDR_HWIK_TEST"])
        XCTAssertNil(getenv("HERDR_HWIK_TEST"))
    }
}
