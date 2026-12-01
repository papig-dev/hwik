import AppKit
import ImageIO
import os

/// 앱 아이콘 캐시. 색인 직후 백그라운드에서 미리 읽어 두어 첫 결과가 늦게 뜨지 않게 한다
/// (콜드 상태에서 NSWorkspace 아이콘 읽기가 한 줄에 수~수십 ms).
final class IconCache {
    static let shared = IconCache()
    static let size = NSSize(width: 32, height: 32)

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "dev.papig.hwik.icons", qos: .utility)

    func icon(forFile path: String) -> NSImage {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let img = Self.load(path)
        cache.setObject(img, forKey: path as NSString)
        return img
    }

    /// 이미지 파일 썸네일(비율 유지, 32pt 안에 맞춤)
    func thumbnail(forImage path: String) -> NSImage? {
        let key = "thumb:" + path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        // 원본(수 MB PNG)을 통째로 풀지 않고 ImageIO로 작게 줄여 읽는다
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(Self.size.width * 2),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        else { return nil }
        let img = Self.render(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), aspectFit: true)
        cache.setObject(img, forKey: key)
        return img
    }

    /// 색 타일(둥근 사각형 그라데이션 + 흰 SF Symbol). 명령·스크립트·계산기 아이콘
    func tile(_ symbol: String, _ color: SearchResult.TileColor) -> NSImage {
        let key = "tile:\(symbol):\(color.rawValue)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = Self.drawTile(symbol, color)
        cache.setObject(img, forKey: key)
        return img
    }

    static func tileColors(_ c: SearchResult.TileColor) -> (NSColor, NSColor) {
        func rgb(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1)
        }
        switch c {
        case .blue: return (rgb(0x5aa2ff), rgb(0x2f6bf0))
        case .orange: return (rgb(0xffb547), rgb(0xf27a1a))
        case .purple: return (rgb(0xb18cff), rgb(0x7b4fe0))
        case .green: return (rgb(0x4fd18b), rgb(0x1f9e5c))
        case .graphite: return (rgb(0x8e95a3), rgb(0x5b6170))
        case .red: return (rgb(0xff7a7a), rgb(0xe0393e))
        case .teal: return (rgb(0x4fd6d0), rgb(0x1a9aa6))
        case .brown: return (rgb(0xd2a273), rgb(0x8f5d34))
        }
    }

    private static func drawTile(_ symbol: String, _ color: SearchResult.TileColor) -> NSImage {
        let size = NSSize(width: 32, height: 32)
        return NSImage(size: size, flipped: false) { rect in
            let (top, bottom) = tileColors(color)
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 7.5, yRadius: 7.5)
            NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
            // 위쪽 얇은 빛
            NSColor.white.withAlphaComponent(0.18).setStroke()
            let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: 7, yRadius: 7)
            inner.lineWidth = 1
            inner.stroke()
            if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [.white]))) {
                let s = sym.size
                sym.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
    }

    func prefetch(_ paths: [String]) {
        queue.async { [cache] in
            let t0 = CACurrentMediaTime()
            var n = 0
            for p in paths where cache.object(forKey: p as NSString) == nil {
                cache.setObject(Self.load(p), forKey: p as NSString)
                n += 1
            }
            let ms = (CACurrentMediaTime() - t0) * 1000
            Logger(subsystem: "dev.papig.hwik", category: "icons")
                .info("prefetched \(n) icons in \(ms, format: .fixed(precision: 0), privacy: .public) ms")
        }
    }

    /// 32pt 비트맵으로 미리 그려 둔다(그릴 때 아이콘 서비스를 다시 부르지 않게).
    private static func load(_ path: String) -> NSImage {
        render(NSWorkspace.shared.icon(forFile: path), aspectFit: false)
    }

    private static func render(_ src: NSImage, aspectFit: Bool) -> NSImage {
        let scale: CGFloat = 2
        let px = NSSize(width: size.width * scale, height: size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else {
            src.size = size
            return src
        }
        rep.size = size          // 컨텍스트를 만들기 전에 정해야 좌표가 pt 단위(2배 해상도)가 된다
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            src.size = size
            return src
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        var target = NSRect(origin: .zero, size: size)
        if aspectFit, src.size.width > 0, src.size.height > 0 {
            let k = min(size.width / src.size.width, size.height / src.size.height)
            let w = src.size.width * k, h = src.size.height * k
            target = NSRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        }
        src.draw(in: target, from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }
}
