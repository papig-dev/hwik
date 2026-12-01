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
        /// 출력이 상한(outputLimit)을 넘어 잘랐고 스크립트를 멈췄다
        var truncated = false
        var ok: Bool { status == 0 && !timedOut && !truncated }
        /// 실패했을 때 보여 줄 한 줄
        var errorLine: String {
            if timedOut { return L("script.timeout") }
            if truncated { return L("script.output_too_large", ["mb": ScriptRunner.outputLimit / 1_000_000]) }
            let s = stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return s.isEmpty ? L("script.exit_code", ["code": status]) : s
        }
    }

    static let shared = ScriptRunner()
    /// 출력 한 쪽(stdout/stderr)의 상한. 넘으면 자르고 스크립트를 멈춘다.
    static let outputLimit = 4_000_000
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
            // 출력은 읽는 대로 모은다(파이프 버퍼 64KB를 넘으면 막히므로). 끝없이 내보내는 스크립트에 메모리가 바닥나지 않게 상한을 둔다.
            let collector = OutputCollector(limit: Self.outputLimit)
            let exited = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in exited.signal() }
            let readers = [out.fileHandleForReading, err.fileHandleForReading]
            for (i, h) in readers.enumerated() {
                collector.group.enter()
                h.readabilityHandler = { [weak p] fh in
                    // 파이프를 EOF까지 살려 둔다: 스크립트가 끝난 뒤에도 `cmd &`로 남은 작업이 출력하면
                    // 읽는 쪽이 닫혀 있으면 SIGPIPE로 죽는다(결과를 낸 뒤엔 읽어서 버린다)
                    _ = (out, err)
                    let d = fh.availableData
                    if d.isEmpty {
                        fh.readabilityHandler = nil
                        collector.close(i)
                    } else if !collector.append(d, to: i), let p, p.isRunning {
                        p.terminate()       // 상한을 넘으면 더 기다리지 않는다
                    }
                }
            }
            do {
                try p.run()
            } catch {
                // 실행 못 했으면 읽기를 떼고 쓰기 쪽도 닫는다(안 닫으면 실행할 때마다 핸들이 남음)
                readers.forEach { $0.readabilityHandler = nil }
                collector.close(0); collector.close(1)      // enter/leave 짝 맞춤(안 맞으면 group 해제 때 libdispatch가 죽인다)
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
                DispatchQueue.main.async {
                    completion(Output(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false))
                }
                return
            }
            // 끝을 프로세스 종료로 본다(파이프 EOF가 아니라): `cmd &`로 출력을 물려받은 자식이 남아도 스크립트는 끝난 것
            var timedOut = false
            if exited.wait(timeout: .now() + timeout) == .timedOut {
                timedOut = true
                p.terminate()
                if exited.wait(timeout: .now() + 1) == .timedOut {
                    kill(p.processIdentifier, SIGKILL)      // SIGTERM을 무시하는 스크립트
                    _ = exited.wait(timeout: .now() + 1)
                }
            }
            // 파이프에 남은 것을 잠깐 더 읽는다(자식이 출력을 쥐고 있어도 기다리지 않음).
            // 읽기는 떼지 않는다 — 남은 자식이 끝날 때(EOF)까지 계속 읽어 버리며, 그때 핸들러가 스스로 떨어진다.
            _ = collector.group.wait(timeout: .now() + 0.3)
            collector.seal()
            collector.close(0); collector.close(1)          // EOF가 안 온 쪽도 짝을 맞춘다(close는 한 번만 센다)
            let (outData, errData, truncated) = collector.result
            let result = Output(status: p.isRunning ? -1 : p.terminationStatus,
                                stdout: String(decoding: outData, as: UTF8.self),
                                stderr: String(decoding: errData, as: UTF8.self),
                                timedOut: timedOut && !truncated,
                                truncated: truncated)
            self.log.info("\(script.url.lastPathComponent, privacy: .public): exit \(result.status) \(timedOut ? "timeout" : "", privacy: .public)")
            // 목록 모드에서 이미 다음 실행으로 넘어갔으면 결과를 버린다
            let stale = cancelPrevious && self.lock.withLock { self.current !== p }
            if stale { return }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

/// 두 파이프(stdout, stderr)의 출력을 상한까지 모은다. 읽기 핸들러는 다른 스레드에서 불리므로 잠금.
private final class OutputCollector {
    let group = DispatchGroup()
    private let limit: Int
    private let lock = NSLock()
    private var data = [Data(), Data()]
    private var open = [true, true]
    private var overflowed = false
    private var sealed = false

    init(limit: Int) { self.limit = limit }

    /// 결과를 낸 뒤: 더 오는 출력(남은 백그라운드 작업)은 버린다
    func seal() { lock.withLock { sealed = true } }

    /// 상한을 넘었으면 false(넘는 부분은 버림)
    func append(_ d: Data, to i: Int) -> Bool {
        lock.withLock {
            if sealed { return true }
            guard !overflowed else { return false }
            let room = limit - data[i].count
            if d.count > room {
                data[i].append(d.prefix(room))
                overflowed = true
                return false
            }
            data[i].append(d)
            return true
        }
    }

    /// EOF. 두 번 불려도 group은 한 번만 뺀다.
    func close(_ i: Int) {
        let first = lock.withLock { () -> Bool in
            guard open[i] else { return false }
            open[i] = false
            return true
        }
        if first { group.leave() }
    }

    var result: (Data, Data, Bool) { lock.withLock { (data[0], data[1], overflowed) } }
}
