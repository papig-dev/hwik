import AppKit
import os

/// macOS가 보호하는 폴더(데스크탑·문서·다운로드) 접근 권한.
/// 권한이 없으면 Spotlight 결과에서 그 폴더 파일이 **조용히 빠진다**(실제로 겪음: 다운로드의 만화 파일이 0건).
/// 폴더 목록을 한 번 읽으면 macOS가 앱별 허락 창을 띄운다. 이미 거부했으면 창 없이 실패한다.
enum FileAccess {
    static var protectedFolders: [URL] {
        let fm = FileManager.default
        return [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory]
            .compactMap { fm.urls(for: $0, in: .userDomainMask).first }
    }

    /// 허락 창이 뜰 수 있어(응답할 때까지 막힘) 백그라운드에서 읽는다. 완료 = 권한 없는 폴더 목록
    static func probe(_ completion: @escaping ([URL]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let missing = protectedFolders.filter { url in
                (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil
            }
            if !missing.isEmpty {
                Logger(subsystem: "dev.papig.hwik", category: "files")
                    .info("no access: \(missing.map(\.lastPathComponent).joined(separator: ","), privacy: .public)")
            }
            DispatchQueue.main.async { completion(missing) }
        }
    }

    static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    static func names(_ urls: [URL]) -> String {
        urls.map { FileManager.default.displayName(atPath: $0.path) }.joined(separator: "·")
    }
}
