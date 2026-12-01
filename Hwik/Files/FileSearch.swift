import AppKit
import os

/// Spotlight 색인으로 파일 이름 검색(NSMetadataQuery). 입력마다 이전 질의를 멈추고 새로 건다.
final class FileSearch: NSObject {
    struct Hit: Equatable {
        let url: URL
        let name: String
        let lastUsed: Date?
        let modified: Date?
        let isFolder: Bool
    }

    struct Request: Equatable {
        let text: String
        let foldersOnly: Bool
    }

    /// 결과가 모이는 중(gathering)에도 여러 번 불린다. 요청이 바뀌었으면 받은 쪽에서 버린다.
    var onResults: ((Request, [Hit]) -> Void)?

    private var query: NSMetadataQuery?
    private var current: Request?
    private var pending: DispatchWorkItem?
    private let log = Logger(subsystem: "dev.papig.hwik", category: "files")
    private var startedAt: CFTimeInterval = 0

    static let maxRaw = 600

    func search(_ text: String, foldersOnly: Bool = false) {
        let req = Request(text: text.trimmingCharacters(in: .whitespaces), foldersOnly: foldersOnly)
        guard req != current else { return }
        current = req
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.start(req) }
        pending = work
        // 빠르게 치는 동안 질의를 쌓지 않게 잠깐 모은다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func cancel() {
        pending?.cancel()
        stopQuery()
        current = nil
    }

    // MARK: 내부

    private func start(_ req: Request) {
        stopQuery()
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.predicate = Self.predicate(for: req)
        q.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        q.notificationBatchingInterval = 0.05
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(gathered(_:)), name: .NSMetadataQueryGatheringProgress, object: q)
        nc.addObserver(self, selector: #selector(gathered(_:)), name: .NSMetadataQueryDidFinishGathering, object: q)
        query = q
        startedAt = CACurrentMediaTime()
        if !q.start() { log.error("spotlight query failed to start") }
    }

    private func stopQuery() {
        guard let q = query else { return }
        q.stop()
        NotificationCenter.default.removeObserver(self, name: nil, object: q)
        query = nil
    }

    static func predicate(for req: Request) -> NSPredicate {
        var parts: [NSPredicate] = []
        let words = req.text.split(whereSeparator: { $0 == " " }).map(String.init)
        if words.isEmpty {
            // 빈 입력: 최근 7일 안에 연 파일
            parts.append(NSPredicate(format: "%K > %@", NSMetadataItemLastUsedDateKey, Date().addingTimeInterval(-7 * 86_400) as NSDate))
        } else {
            for w in words {
                parts.append(NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escapeLike(w))*"))
            }
        }
        if req.foldersOnly {
            parts.append(NSPredicate(format: "%K == %@", NSMetadataItemContentTypeKey, "public.folder"))
        }
        // 조건이 하나면 묶지 않는다: 1개짜리 AND 묶음은 NSMetadataQuery가 예외로 거부해 앱이 죽었다
        // (검색 범위를 정한 질의에서만 검사해서 따로 시험할 땐 안 보였음).
        return parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// LIKE의 와일드카드(* ?)와 \ 를 글자 그대로
    static func escapeLike(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
    }

    @objc private func gathered(_ note: Notification) {
        guard let q = note.object as? NSMetadataQuery, q === query, let req = current else { return }
        let finished = note.name == .NSMetadataQueryDidFinishGathering
        q.disableUpdates()
        let n = min(q.resultCount, Self.maxRaw)
        var hits: [Hit] = []
        hits.reserveCapacity(n)
        let home = NSHomeDirectory()
        for i in 0..<n {
            guard let item = q.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !FileRanker.isExcluded(path, home: home)
            else { continue }
            let type = item.value(forAttribute: NSMetadataItemContentTypeKey) as? String
            hits.append(Hit(url: URL(fileURLWithPath: path),
                            name: (item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? (path as NSString).lastPathComponent)
                                .precomposedStringWithCanonicalMapping,
                            lastUsed: item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date,
                            modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
                            isFolder: type == "public.folder"))
        }
        q.enableUpdates()
        if finished {
            let ms = (CACurrentMediaTime() - startedAt) * 1000
            log.info("spotlight \(q.resultCount) raw, \(hits.count) kept in \(ms, format: .fixed(precision: 0), privacy: .public) ms")
            stopQuery()     // 다 모았으면 실시간 갱신은 필요 없다
            current = nil   // 끝난 질의는 같은 글자로 다시 찾을 수 있게(휴지통으로 옮긴 뒤·⌘K에서 돌아올 때 새 결과가 와야 함)
        }
        onResults?(req, hits)
    }
}

/// 파일 결과 거르기·순위(순수 함수, 테스트 대상)
enum FileRanker {
    /// 결과에서 뺄 경로 조각: 앱 데이터·빌드 산출물·패키지 캐시
    static let excludedFragments = [
        "/Library/", "/node_modules/", "/.git/", "/target/", "/build/", "/DerivedData/", "/.build/",
        "/Pods/", "/.venv/", "/venv/", "/__pycache__/", "/.Trash/", "/.cache/", "/.npm/", "/.cargo/", "/.rustup/",
    ]

    static func isExcluded(_ path: String, home: String) -> Bool {
        if path.hasSuffix(".app") { return true }        // 앱은 런처 기본 검색이 맡는다
        let rel = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return true }   // 숨김 폴더·파일
        return excludedFragments.contains { rel.contains($0) }
    }

    /// 이름 일치(앞부분 > 단어 앞부분 > 포함) + 최근 사용 + 얕은 경로
    static func rank(_ hits: [FileSearch.Hit], query: String, now: Date = Date(), limit: Int = 40) -> [FileSearch.Hit] {
        let q = Array(query.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: .whitespaces))
        let longestWord = query.lowercased().split(separator: " ").max(by: { $0.count < $1.count }).map { Array(String($0)) } ?? []
        func nameScore(_ name: String) -> Double {
            guard !q.isEmpty else { return 0 }
            let t = MatchTarget(name)
            if let s = FuzzyMatcher.score(q, t, mode: .contiguous) { return Double(s) }
            if let s = FuzzyMatcher.score(longestWord, t, mode: .contiguous) { return Double(s) / 2 }
            return 50       // Spotlight가 찾았으니 이름에 단어는 다 들어 있다(순서만 다름)
        }
        func score(_ h: FileSearch.Hit) -> Double {
            var s = nameScore(h.name)
            if let d = h.lastUsed ?? h.modified {
                let days = max(0, now.timeIntervalSince(d) / 86_400)
                s += 250 * pow(0.5, days / 7)            // 최근 1주 안이면 크게
            }
            s -= Double(h.url.pathComponents.count) * 4  // 깊이 묻힌 파일은 조금 아래로
            return s
        }
        let scored: [(FileSearch.Hit, Double)] = hits.map { ($0, score($0)) }
        let sorted = scored.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
        }
        return Array(sorted.prefix(limit).map { $0.0 })
    }
}
