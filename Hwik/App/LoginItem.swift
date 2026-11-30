import Foundation
import ServiceManagement
import os

/// 로그인 시 실행(SMAppService.mainApp). /Applications에서 처음 실행되면 한 번 자동으로 켠다.
enum LoginItem {
    private static let configuredKey = "loginItemConfigured"
    private static let log = Logger(subsystem: "dev.papig.hwik", category: "app")

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var isInApplications: Bool {
        Bundle.main.bundleURL.path.hasPrefix("/Applications/")
    }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(true, forKey: configuredKey)
            log.info("login item \(on ? "on" : "off", privacy: .public): status \(String(describing: SMAppService.mainApp.status), privacy: .public)")
            return true
        } catch {
            log.error("login item \(on ? "on" : "off", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// 개발용 빌드 폴더에서 돌 때는 건드리지 않는다(빌드할 때마다 로그인 항목이 바뀌지 않게)
    static func enableOnFirstInstall() {
        guard isInApplications, !UserDefaults.standard.bool(forKey: configuredKey) else { return }
        set(true)
    }
}
