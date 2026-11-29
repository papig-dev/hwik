import AppKit

/// 파일에 하는 동작. ⌘K 동작 목록과 단축키가 같은 정의를 쓴다.
enum FileAction: String, CaseIterable {
    case open, reveal, quickLook, openWith, moveTo, copyPath, copyFile, trash

    var title: String { L("file_action.\(rawValue)") }

    var shortcut: String {
        switch self {
        case .open: return "↩"
        case .reveal: return "⌘↩"
        case .quickLook: return "⌘Y"
        case .copyPath: return "⌘⇧C"
        case .trash: return "⌘⌫"
        default: return ""
        }
    }

    var symbol: String {
        switch self {
        case .open: return "arrow.up.forward.app"
        case .reveal: return "folder"
        case .quickLook: return "eye"
        case .openWith: return "square.grid.2x2"
        case .moveTo: return "folder.badge.plus"
        case .copyPath: return "link"
        case .copyFile: return "doc.on.doc"
        case .trash: return "trash"
        }
    }
}

enum FileOps {
    /// 옮길 곳에 같은 이름이 있으면 Finder처럼 " 2", " 3"을 붙인 이름
    static func uniqueDestination(for file: URL, in folder: URL, fm: FileManager = .default) -> URL {
        let name = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        var candidate = folder.appendingPathComponent(file.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            let base = "\(name) \(n)"
            candidate = folder.appendingPathComponent(ext.isEmpty ? base : "\(base).\(ext)")
            n += 1
        }
        return candidate
    }

    enum MoveError: Error, Equatable {
        case sameFolder
        case intoItself
    }

    /// 폴더 안으로 옮긴다. 반환 = 새 위치
    static func move(_ file: URL, into folder: URL, fm: FileManager = .default) throws -> URL {
        let src = file.standardizedFileURL, dst = folder.standardizedFileURL
        if src.deletingLastPathComponent().path == dst.path { throw MoveError.sameFolder }
        if dst.path == src.path || dst.path.hasPrefix(src.path + "/") { throw MoveError.intoItself }
        let target = uniqueDestination(for: src, in: dst, fm: fm)
        try fm.moveItem(at: src, to: target)
        return target
    }

    static func copyPath(_ url: URL, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.setString(url.path, forType: .string)
    }

    static func copyText(_ text: String, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func copyFile(_ url: URL, to pb: NSPasteboard = .general) {
        pb.clearContents()
        pb.writeObjects([url as NSURL])
    }

    /// 경로를 ~로 줄여서
    static func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// 이동 폴더 목록이 비었을 때 보여 줄 기본 폴더
    static var defaultFolders: [URL] {
        let fm = FileManager.default
        let dirs: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory]
        return dirs.compactMap { fm.urls(for: $0, in: .userDomainMask).first } + [URL(fileURLWithPath: NSHomeDirectory())]
    }
}
