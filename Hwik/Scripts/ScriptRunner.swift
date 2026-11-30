import Foundation
import os

/// 스크립트 실행. GUI 앱은 셸의 PATH를 모르므로 ~/.local/bin·Homebrew 등을 앞에 붙이고,
/// 로그인 셸의 PATH도 한 번 읽어 합친다.
final class ScriptRunner {
    struct Output: Equatable {
        let status: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
        var ok: Bool { status == 0 && !timedOut }
        /// 실패했을 때 보여 줄 한 줄
        var errorLine: String {
            if timedOut { return L("script.timeout") }
            let s = stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return s.isEmpty ? L("script.exit_code", ["code": status]) : s
        }
    }

    static let shared = ScriptRunner()
    private let queue = DispatchQueue(label: "dev.papig.hwik.scripts", qos: .userInitiated, attributes: .concurrent)
    private let log = Logger(subsystem: "dev.papig.hwik", category: "scripts")
    private var loginPath: String?
    private var current: Process?
    private let lock = NSLock()

    static let extraPaths: [String] = [
        NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
        "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ]

    /// 앱 시작 때 백그라운드로 로그인 셸 PATH를 읽어 둔다(.zprofile/.zshrc의 추가 경로)
    /// -i가 있어야 .zshrc를 읽는다(VS Code 등도 같은 방식). stdin 없음·3초 제한으로 대화형 부작용을 막는다.
    func warmUpPath() {
        queue.async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lic", "printf '__HWIK_PATH__%s' \"$PATH\""]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { return }
            let deadline = Date().addingTimeInterval(3)
            while p.isRunning && Date() < deadline { usleep(20_000) }
            if p.isRunning { p.terminate(); return }
            let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if let r = s.range(of: "__HWIK_PATH__") {
                let path = String(s[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                self?.lock.withLock { self?.loginPath = path }
            }
        }
    }

    var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        var parts = Self.extraPaths
        let login = lock.withLock { loginPath }
        for p in ((login ?? "") + ":" + (env["PATH"] ?? "")).split(separator: ":").map(String.init) where !p.isEmpty && !parts.contains(p) {
            parts.append(p)
        }
        env["PATH"] = parts.joined(separator: ":")
        env["HWIK"] = "1"
        env["HWIK_LANG"] = L10n.shared.code      // 스크립트가 휙 언어를 따라 출력할 수 있게
        env["LANG"] = env["LANG"] ?? "ko_KR.UTF-8"
        return env
    }

    /// 실행. 실행 권한이 있으면 그대로(#! 따름), 없으면 /bin/sh로. 완료는 메인 스레드.
    /// cancelPrevious: 목록(list) 모드처럼 입력마다 다시 돌릴 때 이전 실행을 멈춘다.
    func run(_ script: ScriptCommand, argument: String?, timeout: TimeInterval = 30, cancelPrevious: Bool = false,
             completion: @escaping (Output) -> Void) {
        let env = environment
        queue.async { [weak self] in
            guard let self else { return }
            let p = Process()
            let path = script.url.path
            if FileManager.default.isExecutableFile(atPath: path) {
                p.executableURL = script.url
                p.arguments = argument.map { [$0] } ?? []
            } else {
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = [path] + (argument.map { [$0] } ?? [])
            }
            p.environment = env
            p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.standardInput = FileHandle.nullDevice
            if cancelPrevious {
                self.lock.withLock {
                    if let prev = self.current, prev.isRunning { prev.terminate() }
                    self.current = p
                }
            }
            // 출력이 파이프 버퍼(64KB)를 넘으면 막히므로 끝날 때까지 읽으며 기다린다
            var outData = Data(), errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
            group.enter()
            DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
            do {
                try p.run()
            } catch {
                // 실행 못 했으면 쓰기 쪽을 닫아야 읽는 스레드가 끝난다(안 닫으면 실행할 때마다 스레드 두 개가 멈춘 채 남음)
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
                DispatchQueue.main.async {
                    completion(Output(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false))
                }
                return
            }
            var timedOut = false
            if group.wait(timeout: .now() + timeout) == .timedOut {
                timedOut = true
                p.terminate()
                if group.wait(timeout: .now() + 1) == .timedOut, p.isRunning {
                    kill(p.processIdentifier, SIGKILL)      // SIGTERM을 무시하는 스크립트
                }
                _ = group.wait(timeout: .now() + 1)         // 읽는 스레드가 다 읽은 뒤에 결과를 본다
            }
            p.waitUntilExit()
            let result = Output(status: p.terminationStatus,
                                stdout: String(data: outData, encoding: .utf8) ?? "",
                                stderr: String(data: errData, encoding: .utf8) ?? "",
                                timedOut: timedOut)
            self.log.info("\(script.url.lastPathComponent, privacy: .public): exit \(result.status) \(timedOut ? "timeout" : "", privacy: .public)")
            // 목록 모드에서 이미 다음 실행으로 넘어갔으면 결과를 버린다
            let stale = cancelPrevious && self.lock.withLock { self.current !== p }
            if stale { return }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
