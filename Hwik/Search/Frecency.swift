import Foundation

/// 사용 기록: 자주·최근 실행한 항목을 위로. Alfred처럼 "이 입력에서 고른 항목"도 따로 배운다.
/// 저장: ~/Library/Application Support/Hwik/usage.json (M2에서 SQLite로 옮길 수 있음)
final class Frecency {
    struct Entry: Codable {
        var count: Int
        var last: Date
    }
    struct Data: Codable {
        var items: [String: Entry] = [:]
        /// 입력(소문자, 최대 12자) → 항목 ID → 횟수
        var queries: [String: [String: Int]] = [:]
    }

    private(set) var data = Data()
    private let fileURL: URL?
    private let now: () -> Date

    init(fileURL: URL? = Frecency.defaultURL, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.now = now
        if let fileURL, let raw = try? Foundation.Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode(Data.self, from: raw) {
                data = decoded
            } else {
                // 못 읽으면 덮어쓰지 않게 옆으로 치워 둔다
                try? FileManager.default.moveItem(at: fileURL, to: fileURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))"))
            }
        }
    }

    static var defaultURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Hwik/usage.json")
    }

    static func queryKey(_ q: String) -> String? {
        let k = String(q.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces).lowercased().prefix(12))
        return k.isEmpty ? nil : k
    }

    /// 입력과 무관한 사용 점수(0~120). 자주 + 최근일수록 크다.
    func usage(id: String) -> Double {
        guard let e = data.items[id] else { return 0 }
        let days = max(0, now().timeIntervalSince(e.last) / 86_400)
        let decay = pow(0.5, days / 14)                      // 2주마다 절반
        return min(120, 30 * log(1 + Double(e.count))) * max(0.25, decay)
    }

    /// 점수 가산. 일반 사용 빈도는 최대 +120, 같은 입력에서 고른 적 있으면 최대 +350.
    func boost(id: String, query: String) -> Int {
        var b = usage(id: id)
        if let k = Self.queryKey(query), let n = data.queries[k]?[id] {
            b += min(350, 200 + 50 * Double(n - 1))
        }
        return Int(b)
    }

    func record(id: String, query: String) {
        var e = data.items[id] ?? Entry(count: 0, last: now())
        e.count += 1
        e.last = now()
        data.items[id] = e
        if let k = Self.queryKey(query) {
            data.queries[k, default: [:]][id, default: 0] += 1
        }
        prune()
        save()
    }

    private func prune() {
        if data.queries.count > 2000 {
            // 가장 적게 쓴 입력부터 버린다
            let sorted = data.queries.sorted { $0.value.values.reduce(0, +) < $1.value.values.reduce(0, +) }
            for (k, _) in sorted.prefix(data.queries.count - 1500) { data.queries[k] = nil }
        }
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let raw = try JSONEncoder().encode(data)
            try raw.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Hwik: usage save failed: \(error)")
        }
    }
}
