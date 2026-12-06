import Foundation

/// 터미널(herdr·tmux·Ghostty 등) 안에서 `open`으로 띄우면 그 세션의 변수가 휙에 들어오고,
/// 휙이 여는 앱·스크립트까지 그대로 물려받는다(새 터미널이 자기가 herdr 안이라고 착각하는 식).
/// 메뉴 막대 앱은 어느 터미널의 자식도 아니니 시작할 때 지운다. 목록은 dusktty `pty.rs`의 INHERITED와 같다.
enum TerminalEnv {
    /// 이 이름으로 시작하는 변수
    static let prefixes = ["GHOSTTY_", "HERDR_", "TMUX", "ITERM_", "WEZTERM_", "KITTY_", "ALACRITTY_", "ZELLIJ"]
    /// 정확히 이 이름인 변수(터미널 종류·세션 표시)
    static let names: Set<String> = ["TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID",
                                     "VTE_VERSION", "WT_SESSION", "WT_PROFILE_ID"]

    static func inherited(in env: [String: String]) -> [String] {
        env.keys.filter { key in names.contains(key) || prefixes.contains { key.hasPrefix($0) } }.sorted()
    }

    /// 지운 변수 이름들
    @discardableResult
    static func scrub() -> [String] {
        let keys = inherited(in: ProcessInfo.processInfo.environment)
        for key in keys { unsetenv(key) }
        return keys
    }
}
