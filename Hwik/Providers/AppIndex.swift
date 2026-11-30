import AppKit
import os

/// 설치된 앱 색인. 앱 폴더를 훑어 한글·영어 이름을 모두 모은다. 폴더가 바뀌면 다시 훑는다.
final class AppIndex {
    static let roots: [String] = [
        "/Applications",
        "/System/Applications",
        "/System/Library/CoreServices/Applications",
        // Safari는 여기 있다. /Applications/Safari.app은 숨김 표시가 붙은 링크라 skipsHiddenFiles에 걸려 빠졌다.
        "/System/Cryptexes/App/System/Applications",
        NSHomeDirectory() + "/Applications",
    ]
    /// 폴더 감시 외에 따로 넣는 앱
    static let extraApps: [String] = ["/System/Library/CoreServices/Finder.app"]

    private(set) var items: [SearchItem] = []
    var onChange: (() -> Void)?

    private let queue = DispatchQueue(label: "dev.papig.hwik.appindex", qos: .utility)
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var pendingRescan: DispatchWorkItem?
    private let log = Logger(subsystem: "dev.papig.hwik", category: "apps")

    /// 앱 시작 시 한 번. 끝나면 메인 스레드에서 items 교체.
    func start() {
        rescan()
        watch()
    }

    func rescan() {
        queue.async { [weak self] in
            let t0 = CACurrentMediaTime()
            let found = Self.scan(roots: Self.roots, extras: Self.extraApps, languages: Self.preferredKoreanFirst)
            let ms = (CACurrentMediaTime() - t0) * 1000
            DispatchQueue.main.async {
                guard let self else { return }
                self.items = found
                self.lastUsedRefreshedAt = Date()
                IconCache.shared.prefetch(found.map(\.url.path))
                self.log.info("indexed \(found.count) apps in \(ms, format: .fixed(precision: 0), privacy: .public) ms")
                self.onChange?()
            }
        }
    }

    /// macOS 마지막 실행 시각을 다시 읽는다(제안 목록용). 패널을 열 때 부르며 1분에 한 번까지만.
    private var lastUsedRefreshedAt: Date = .distantPast
    func refreshLastUsedIfStale() {
        guard Date().timeIntervalSince(lastUsedRefreshedAt) > 60, !items.isEmpty else { return }
        lastUsedRefreshedAt = Date()
        let snapshot = items.map { ($0.id, $0.url) }
        queue.async { [weak self] in
            var dates: [String: Date] = [:]
            for (id, url) in snapshot { dates[id] = Self.lastUsedDate(url) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.items = self.items.map { var c = $0; c.lastUsed = dates[c.id] ?? c.lastUsed; return c }
            }
        }
    }

    // MARK: 감시

    private func watch() {
        let dirs = Self.roots + ["/Applications/Utilities", "/System/Applications/Utilities"]
        for dir in dirs {
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            src.setEventHandler { [weak self] in self?.scheduleRescan() }
            src.setCancelHandler { close(fd) }
            src.resume()
            watchers.append(src)
        }
    }

    private func scheduleRescan() {
        pendingRescan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rescan() }
        pendingRescan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)   // 설치 중 여러 번 바뀌므로 모아서
    }

    // MARK: 훑기 (백그라운드)

    /// 이름을 고를 언어 순서. 시스템이 한국어면 한글 이름이 제목이 된다.
    static var preferredKoreanFirst: [String] {
        let preferred = Locale.preferredLanguages.map { String($0.prefix(2)) }
        return preferred.first == "ko" ? ["ko", "en"] : ["en", "ko"]
    }

    static func scan(roots: [String], extras: [String], languages: [String]) -> [SearchItem] {
        var bundles: [URL] = []
        let fm = FileManager.default
        for root in roots {
            let url = URL(fileURLWithPath: root)
            guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e {
                if u.pathExtension == "app" {
                    bundles.append(u)
                } else if e.level >= 3 {
                    e.skipDescendants()                 // /Applications/회사/폴더/X.app 까지만
                }
            }
        }
        bundles += extras.map { URL(fileURLWithPath: $0) }.filter { fm.fileExists(atPath: $0.path) }

        var seenBundleIDs = Set<String>()
        var seenPaths = Set<String>()
        var out: [SearchItem] = []
        for var b in bundles {
            let resolved = b.resolvingSymlinksInPath().path
            guard seenPaths.insert(resolved).inserted else { continue }
            // Cryptex 안의 앱(Safari)은 사용자가 아는 /Applications 링크 경로로(Finder에서 보기·경로 복사가 낯선 Preboot 경로가 되지 않게)
            if b.path.contains("/Cryptexes/") {
                let link = URL(fileURLWithPath: "/Applications").appendingPathComponent(b.lastPathComponent)
                if link.resolvingSymlinksInPath().path == resolved { b = link }
            }
            guard let item = makeItem(b, languages: languages) else { continue }
            if let bid = item.bundleID {
                guard seenBundleIDs.insert(bid).inserted else { continue }   // 같은 앱 두 벌이면 먼저 찾은 쪽(/Applications)
            }
            out.append(item.item)
        }
        return out
    }

    static func makeItem(_ url: URL, languages: [String]) -> (item: SearchItem, bundleID: String?)? {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        let info = NSDictionary(contentsOf: infoURL) as? [String: Any] ?? [:]
        if (info["LSBackgroundOnly"] as? Bool) == true { return nil }
        if let s = info["LSBackgroundOnly"] as? String, s == "1" || s.lowercased() == "yes" { return nil }

        let fileName = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        let base = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
        var localized: [String: String] = [:]
        for lang in ["ko", "en"] {
            if let n = localizedName(url, lang: lang) { localized[lang] = n }
        }
        // 제목: 선호 언어의 지역화 이름 → 파일 이름(사용자가 Finder에서 보는 이름)
        var title = fileName
        for lang in languages {
            if let n = localized[lang], !n.isEmpty { title = n; break }
        }
        // 한국어 우선인데 한글 이름이 없으면 파일 이름(밀리의서재.app처럼 파일 이름이 한글인 경우 포함)
        if languages.first == "ko", localized["ko"] == nil { title = fileName }

        let names = [title, localized["ko"], localized["en"], base, fileName].compactMap { $0 }
        let english = [localized["en"], base, fileName].compactMap { $0 }.first { !Hangul.containsHangul($0) && $0 != title }
        // 표준 앱 폴더에 있으면 경로는 생략(잡음), 그 밖(~/Applications/Chrome Apps 등)이면 위치를 보여 준다
        let parent = url.deletingLastPathComponent().path
        let standard = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"]
        // Cryptex 경로는 /System/Volumes/Preboot/…로 풀려서 온다
        let isStandard = standard.contains(parent) || parent.hasSuffix("/Cryptexes/App/System/Applications")
        let subtitle = english ?? (isStandard ? "" : parent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        let item = SearchItem(id: url.path, kind: .app, title: title, subtitle: subtitle, url: url, names: names,
                              lastUsed: lastUsedDate(url))
        return (item, info["CFBundleIdentifier"] as? String)
    }

    static func lastUsedDate(_ url: URL) -> Date? {
        guard let md = MDItemCreate(kCFAllocatorDefault, url.path as CFString) else { return nil }
        return MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date
    }

    /// 지역화된 앱 이름: <lang>.lproj/InfoPlist.strings 또는 InfoPlist.loctable(시스템 앱)
    static func localizedName(_ url: URL, lang: String) -> String? {
        let res = url.appendingPathComponent("Contents/Resources")
        let candidates = lang == "en" ? ["en", "English", "Base"] : [lang, lang == "ko" ? "Korean" : lang]
        for dir in candidates {
            let strings = res.appendingPathComponent("\(dir).lproj/InfoPlist.strings")
            if let d = NSDictionary(contentsOf: strings) as? [String: Any],
               let n = (d["CFBundleDisplayName"] as? String) ?? (d["CFBundleName"] as? String),
               !n.isEmpty {
                return n.precomposedStringWithCanonicalMapping
            }
        }
        let loctable = res.appendingPathComponent("InfoPlist.loctable")
        if let d = NSDictionary(contentsOf: loctable) as? [String: Any],
           let table = d[lang] as? [String: Any],
           let n = (table["CFBundleDisplayName"] as? String) ?? (table["CFBundleName"] as? String),
           !n.isEmpty {
            return n.precomposedStringWithCanonicalMapping
        }
        return nil
    }
}
