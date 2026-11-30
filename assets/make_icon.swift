// 휙(Hwik) 앱 아이콘. 안(variant)별로 그린다.
// swift assets/make_icon.swift <s|a|b|c|c1~c4|n1~n4> <out.png> [size]   확정 안 = s(밤하늘 별똥별)
import AppKit
import CoreGraphics
import CoreText

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "a"
let out = args.count > 2 ? args[2] : "icon-1024.png"
let px = args.count > 3 ? Double(args[3])! : 1024
let k = px / 1024        // 1024 기준 좌표를 이 크기로

let space = CGColorSpace(name: CGColorSpace.sRGB)!
var ctx = CGContext(data: nil, width: Int(px), height: Int(px), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.scaleBy(x: k, y: k)
let mainCtx = ctx

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// macOS 아이콘 격자: 1024 캔버스 가운데 824 둥근 사각형
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

func background(_ top: UInt32, _ bottom: UInt32, shadowBase: UInt32, shine: CGFloat = 0.18) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 28 * k, color: rgb(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(shadowBase))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let g = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    // 위쪽 은은한 빛
    let glow = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, shine), rgb(0xffffff, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: tile.midX - 120, y: tile.maxY - 60), startRadius: 0,
                           endCenter: CGPoint(x: tile.midX - 120, y: tile.maxY - 60), endRadius: 560, options: [])
}

func endBackground() { ctx.restoreGState() }

/// 속도선: 오른쪽 끝이 둥근 가로 막대, 왼쪽으로 갈수록 투명
func streak(x: CGFloat, y: CGFloat, length: CGFloat, thick: CGFloat, alpha: CGFloat = 1) {
    ctx.saveGState()
    let r = CGRect(x: x, y: y - thick / 2, width: length, height: thick)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: thick / 2, cornerHeight: thick / 2, transform: nil))
    ctx.clip()
    let g = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0), rgb(0xffffff, alpha)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: r.minX, y: y), end: CGPoint(x: r.maxX, y: y), options: [])
    ctx.restoreGState()
}

func softShadow(_ draw: () -> Void) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 30 * k, color: rgb(0x000000, 0.28))
    draw()
    ctx.restoreGState()
}


// MARK: 별똥별(확정 안) — 밤하늘, 성운, 별, 행성 지평선, 빛줄기 별똥별
// 빛은 따로 그린 층을 흐리게(가우시안) 해서 더하기(plusLighter)로 합친다. 각진 도형이 남지 않게.

import CoreImage

struct LCG {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(Double((state >> 33) & 0x7fffffff) / Double(0x7fffffff))
    }
}

let ci = CIContext(options: [.workingColorSpace: space])

/// 1024 좌표로 그리는 투명 층
func layer(_ draw: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: Int(px), height: Int(px), bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: k, y: k)
    c.setLineCap(.round)
    draw(c)
    return c.makeImage()!
}

/// 흐리게(sigma는 1024 기준 pt)
func blur(_ img: CGImage, _ sigma: CGFloat) -> CGImage {
    guard sigma > 0 else { return img }
    let input = CIImage(cgImage: img)
    let out = input.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma * k)).cropped(to: input.extent)
    return ci.createCGImage(out, from: input.extent)!
}

func composite(_ img: CGImage, _ mode: CGBlendMode = .plusLighter, alpha: CGFloat = 1) {
    ctx.saveGState()
    ctx.setBlendMode(mode)
    ctx.setAlpha(alpha)
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    ctx.restoreGState()
}

func radialIn(_ c: CGContext, _ center: CGPoint, _ r: CGFloat, _ colors: [CGColor], _ locs: [CGFloat]) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
    c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
}

/// 머리(t=0)에서 끝(t=1)으로 가늘어지고 옅어지는 곡선 획. 짧은 선분을 둥근 끝으로 이어 그려 매끈하게.
func taperedStroke(_ c: CGContext, head: CGPoint, control: CGPoint, end: CGPoint, width w0: CGFloat,
                   color: (CGFloat) -> CGColor, widthPow: CGFloat = 1.25, upTo: CGFloat = 1) {
    let n = 220
    func pt(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * head.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * head.y + 2 * u * t * control.y + t * t * end.y)
    }
    // 끝(가는 쪽)부터 그려서 머리 쪽이 위에 오게
    for i in stride(from: n - 1, through: 0, by: -1) {
        let t0 = CGFloat(i) / CGFloat(n), t1 = CGFloat(i + 1) / CGFloat(n)
        guard t0 <= upTo else { continue }
        let w = w0 * pow(1 - t0, widthPow)
        guard w > 0.3 else { continue }
        c.setStrokeColor(color(t0))
        c.setLineWidth(w)
        c.move(to: pt(t0))
        c.addLine(to: pt(t1))
        c.strokePath()
    }
}

/// 가늘게 뻗는 빛살 한 줄(가운데가 굵고 밝음)
func ray(_ c: CGContext, _ center: CGPoint, angle: CGFloat, length: CGFloat, width: CGFloat, alpha: CGFloat) {
    c.saveGState()
    c.translateBy(x: center.x, y: center.y)
    c.rotate(by: angle)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: -length, y: 0))
    p.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: 0, y: width))
    p.addQuadCurve(to: CGPoint(x: -length, y: 0), control: CGPoint(x: 0, y: -width))
    c.addPath(p)
    c.clip()
    radialIn(c, .zero, length, [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha),
                               CGColor(srgbRed: 0.85, green: 0.9, blue: 1, alpha: alpha * 0.35),
                               CGColor(srgbRed: 0.85, green: 0.9, blue: 1, alpha: 0)], [0, 0.3, 1])
    c.restoreGState()
}

func drawShootingStar(small: Bool) {
    // 모든 내용을 한 층에 그리고 둥근 모양으로 한 번만 자른다. 바탕을 따로 깔면 모서리 안티에일리어싱 틈으로
    // 바탕색이 2px 비쳐 어두운 호가 생겼다.
    let content = CGContext(data: nil, width: Int(px), height: Int(px), bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    content.scaleBy(x: k, y: k)
    ctx = content
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // 하늘
    let sky = CGGradient(colorsSpace: space, colors: [rgb(0x27314f), rgb(0x161b30), rgb(0x0c0f1b)] as CFArray,
                         locations: [0, 0.55, 1])!
    // 시작·끝 바깥도 칠한다(안 하면 왼쪽 위 모서리가 비어 바탕이 비친다)
    ctx.drawLinearGradient(sky, start: CGPoint(x: 260, y: 924), end: CGPoint(x: 700, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // 성운: 흐린 덩어리 몇 개를 크게 흐려서
    let nebula = blur(layer { c in
        for (x, y, r, col, a) in [(650.0, 690.0, 260.0, 0x6a5cf0 as UInt32, 0.42), (520, 560, 200, 0x8a6cff, 0.25),
                                   (300, 470, 230, 0x2a9fd6, 0.22), (800, 830, 170, 0xc07cff, 0.22),
                                   (230, 760, 150, 0x4a6cff, 0.16)] {
            radialIn(c, CGPoint(x: x, y: y), CGFloat(r), [rgb(col, CGFloat(a)), rgb(col, 0)], [0, 1])
        }
    }, 40)
    composite(nebula, .screen)

    // 별똥별 경로: 오른쪽 위 머리, 왼쪽 아래로 살짝 휘며 사라지는 꼬리
    let head = CGPoint(x: 688, y: 664)
    let end = CGPoint(x: 168, y: 336)
    let control = CGPoint(x: 400, y: 420)

    // 별
    var rng = LCG(state: 20261129)
    let stars = layer { c in
        let n = small ? 7 : 90
        for i in 0..<n {
            let x = 120 + rng.next() * 784, y = 300 + rng.next() * 610
            if hypot(x - head.x, y - head.y) < 120 { continue }
            let big = rng.next()
            var r = 0.7 + big * big * big * 2.6
            var a = 0.28 + rng.next() * 0.62
            if small { r = 5; a = 0.75 }
            let tint: UInt32 = i % 9 == 0 ? 0xffe4bf : (i % 4 == 0 ? 0xcddbff : 0xffffff)
            c.setFillColor(rgb(tint, a))
            c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }
    composite(blur(stars, small ? 0 : 0.6), .plusLighter)
    if !small {
        // 밝은 별 몇 개는 빛번짐 + 작은 빛살
        let bright = layer { c in
            for (x, y, s) in [(262.0, 790.0, 1.0), (826.0, 470.0, 0.8), (470.0, 852.0, 0.6), (160.0, 560.0, 0.55)] {
                let p = CGPoint(x: x, y: y), s = CGFloat(s)
                radialIn(c, p, 26 * s, [rgb(0xffffff, 0.9), rgb(0xcfdcff, 0.25), rgb(0xcfdcff, 0)], [0, 0.25, 1])
                ray(c, p, angle: 0, length: 40 * s, width: 2.2 * s, alpha: 0.8)
                ray(c, p, angle: .pi / 2, length: 40 * s, width: 2.2 * s, alpha: 0.8)
            }
        }
        composite(blur(bright, 0.8))
    }

    // 행성 지평선: 아래쪽의 아주 큰 원, 가장자리에 대기 빛
    let planetC = CGPoint(x: 560, y: -1720), planetR: CGFloat = 1990
    let atmosphere = blur(layer { c in
        c.setStrokeColor(rgb(0x6f8dff, 0.85))
        c.setLineWidth(10)
        c.addArc(center: planetC, radius: planetR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        c.strokePath()
        c.setStrokeColor(rgb(0x4b6ae0, 0.35))
        c.setLineWidth(70)
        c.addArc(center: planetC, radius: planetR + 20, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        c.strokePath()
    }, 14)
    composite(atmosphere)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: planetC.x - planetR, y: planetC.y - planetR, width: planetR * 2, height: planetR * 2))
    ctx.clip()
    let ground = CGGradient(colorsSpace: space, colors: [rgb(0x141a33), rgb(0x080a12)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(ground, start: CGPoint(x: 0, y: planetC.y + planetR), end: CGPoint(x: 0, y: 100), options: [])
    // 별똥별 쪽에서 비치는 옅은 빛
    radialIn(ctx, CGPoint(x: 640, y: planetC.y + planetR), 380, [rgb(0x7f97ff, 0.22), rgb(0x7f97ff, 0)], [0, 1])
    ctx.restoreGState()
    let rim = layer { c in
        c.setStrokeColor(rgb(0xb9c8ff, 0.9))
        c.setLineWidth(2.5)
        c.addArc(center: planetC, radius: planetR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        c.strokePath()
    }
    composite(blur(rim, 0.8))

    // 별똥별 — 넓은 빛 / 꼬리 / 뜨거운 중심 / 불티 / 머리 / 빛살
    let w0: CGFloat = small ? 46 : 30
    let glow = layer { c in
        taperedStroke(c, head: head, control: control, end: end, width: w0 * 4.2, color: { t in
            rgb(0x7b86ff, 0.55 * pow(1 - t, 1.4))
        }, widthPow: 0.9)
    }
    composite(blur(glow, small ? 30 : 34))
    let tail = layer { c in
        taperedStroke(c, head: head, control: control, end: end, width: w0, color: { t in
            // 머리 흰색 → 하늘빛 → 보랏빛으로 사라짐
            let r = 1 - 0.45 * t, g = 1 - 0.38 * t, b: CGFloat = 1
            return CGColor(srgbRed: r, green: g, blue: b, alpha: pow(1 - t, 1.5))
        })
    }
    composite(blur(tail, small ? 3 : 4))
    composite(blur(tail, 1.2), alpha: 0.6)
    let hot = layer { c in
        taperedStroke(c, head: head, control: control, end: end, width: w0 * 0.34, color: { t in
            rgb(0xffffff, pow(1 - t, 2.2))
        }, upTo: 0.55)
    }
    composite(blur(hot, 1))
    if !small {
        var pr = LCG(state: 11)
        let sparks = layer { c in
            for i in 0..<26 {
                let t = 0.08 + pr.next() * 0.62
                let u = 1 - t
                let bx = u * u * head.x + 2 * u * t * control.x + t * t * end.x
                let by = u * u * head.y + 2 * u * t * control.y + t * t * end.y
                let spread = (pr.next() - 0.5) * (30 + t * 120)
                let x = bx - 0.55 * spread, y = by + 0.83 * spread
                let r = 3.4 * (1 - t) + 0.8
                c.setFillColor(rgb(i % 4 == 0 ? 0xffe8c8 : 0xe9efff, 0.9 * (1 - t)))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
        composite(blur(sparks, 0.9))
    }
    let bloom = layer { c in
        radialIn(c, head, small ? 120 : 110, [rgb(0xffffff, 0.95), rgb(0xc9d6ff, 0.45), rgb(0x9aa8ff, 0)], [0, 0.35, 1])
    }
    composite(blur(bloom, 10))
    let core = layer { c in
        let r: CGFloat = small ? 30 : 21
        c.setFillColor(rgb(0xffffff))
        c.fillEllipse(in: CGRect(x: head.x - r, y: head.y - r, width: r * 2, height: r * 2))
    }
    composite(blur(core, small ? 2 : 1.5))
    composite(blur(core, 0.5))
    if !small {
        let rays = layer { c in
            ray(c, head, angle: 0.18, length: 230, width: 3.4, alpha: 0.85)
            ray(c, head, angle: 0.18 + .pi / 2, length: 170, width: 3.0, alpha: 0.75)
            ray(c, head, angle: 0.18 + .pi / 4, length: 70, width: 2.0, alpha: 0.45)
            ray(c, head, angle: 0.18 - .pi / 4, length: 70, width: 2.0, alpha: 0.45)
        }
        composite(blur(rays, 1.2))
    }

    // 마감: 위쪽 광택, 테두리 안쪽 얇은 빛
    let sheen = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.08), rgb(0xffffff, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.maxY - 320), options: [])
    // 테두리 안쪽 얇은 빛(모양을 그대로 따라 그려 잘린 안쪽 절반만 남김)
    ctx.addPath(shape)
    ctx.setStrokeColor(rgb(0xffffff, 0.14))
    ctx.setLineWidth(5)
    ctx.strokePath()
    ctx.restoreGState()

    // 본 캔버스에 그림자와 함께 한 번에 올린다
    ctx = mainCtx
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 28 * k, color: rgb(0x000000, 0.42))   // 그림자는 scale 영향을 안 받아 직접 맞춤
    ctx.draw(content.makeImage()!, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    ctx.restoreGState()
}

switch variant {
case "a":
    // A: 빠른 돋보기 — 남보라 바탕, 흰 돋보기 + 뒤로 흐르는 속도선
    background(0x5b5bf0, 0x2a1b6e, shadowBase: 0x2a1b6e)
    streak(x: 150, y: 620, length: 250, thick: 34, alpha: 0.9)
    streak(x: 190, y: 545, length: 215, thick: 30, alpha: 0.75)
    streak(x: 230, y: 470, length: 180, thick: 26, alpha: 0.55)
    softShadow {
        let c = CGPoint(x: 590, y: 570), r: CGFloat = 145
        ctx.setStrokeColor(rgb(0xffffff))
        ctx.setLineWidth(56)
        ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.setLineCap(.round)
        ctx.setLineWidth(78)
        let a = -CGFloat.pi / 4
        ctx.move(to: CGPoint(x: c.x + cos(a) * (r + 30), y: c.y + sin(a) * (r + 30)))
        ctx.addLine(to: CGPoint(x: c.x + cos(a) * (r + 140), y: c.y + sin(a) * (r + 140)))
        ctx.strokePath()
    }
    endBackground()

case "b":
    // B: 휙 글자 — 주황·분홍 바탕, 굵은 "휙"이 기울어져 날아감
    background(0xff9a3c, 0xe8366f, shadowBase: 0xb0284f)
    streak(x: 150, y: 640, length: 260, thick: 28, alpha: 0.7)
    streak(x: 130, y: 520, length: 300, thick: 32, alpha: 0.85)
    streak(x: 170, y: 400, length: 230, thick: 26, alpha: 0.6)
    softShadow {
        let font = CTFontCreateWithName("AppleSDGothicNeo-Heavy" as CFString, 470, nil)
        let attr = NSAttributedString(string: "휙", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): rgb(0xffffff),
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.translateBy(x: 590, y: 520)
        ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0))   // 앞으로 기울임
        ctx.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
    endBackground()

case "s":
    drawShootingStar(small: px <= 64)

case "n1":
    // 밤하늘 + 별똥별: 밝은 머리와 길게 사라지는 꼬리가 대각선으로 휙
    background(0x2b3446, 0x10141d, shadowBase: 0x0b0e14, shine: 0.10)
    // 배경의 작은 별들
    for (x, y, r, a) in [(250.0, 760.0, 7.0, 0.55), (330, 300, 5, 0.4), (720, 790, 6, 0.5), (800, 360, 4, 0.35), (520, 230, 5, 0.3), (210, 520, 4, 0.35)] {
        ctx.setFillColor(rgb(0xffffff, CGFloat(a)))
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    let head = CGPoint(x: 680, y: 620), tailEnd = CGPoint(x: 190, y: 280)
    // 꼬리: 머리 쪽이 굵고 밝은 쐐기 모양
    ctx.saveGState()
    let ang = atan2(head.y - tailEnd.y, head.x - tailEnd.x)
    let nx = -sin(ang), ny = cos(ang)
    let w: CGFloat = 78
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: head.x + nx * w, y: head.y + ny * w))
    tail.addLine(to: tailEnd)
    tail.addLine(to: CGPoint(x: head.x - nx * w, y: head.y - ny * w))
    tail.closeSubpath()
    ctx.addPath(tail)
    ctx.clip()
    let tg = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0), rgb(0x9fb4ff, 0.35), rgb(0xffffff, 0.95)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(tg, start: tailEnd, end: head, options: [])
    ctx.restoreGState()
    // 머리: 빛번짐 + 흰 원
    let halo = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.9), rgb(0xb8c8ff, 0.35), rgb(0xb8c8ff, 0)] as CFArray,
                          locations: [0, 0.35, 1])!
    ctx.drawRadialGradient(halo, startCenter: head, startRadius: 0, endCenter: head, endRadius: 230, options: [])
    ctx.setFillColor(rgb(0xffffff))
    ctx.fillEllipse(in: CGRect(x: head.x - 88, y: head.y - 88, width: 176, height: 176))
    endBackground()

case "n2":
    // 밤하늘 + 스우시: 굵은 곡선 한 획(왼쪽은 가늘고 투명, 오른쪽 끝은 굵고 밝게)
    background(0x2b3446, 0x10141d, shadowBase: 0x0b0e14, shine: 0.10)
    softShadow {
        let path = CGMutablePath()
        // 아래 곡선(바깥)과 위 곡선(안쪽)으로 초승달처럼 두께가 변하는 띠
        path.move(to: CGPoint(x: 190, y: 360))
        path.addCurve(to: CGPoint(x: 830, y: 730), control1: CGPoint(x: 470, y: 150), control2: CGPoint(x: 820, y: 360))
        path.addCurve(to: CGPoint(x: 190, y: 360), control1: CGPoint(x: 610, y: 470), control2: CGPoint(x: 400, y: 360))
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let g = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.25), rgb(0xffffff, 1)] as CFArray, locations: [0, 0.8])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 190, y: 360), end: CGPoint(x: 830, y: 730), options: [])
        ctx.restoreGState()
    }
    endBackground()

case "n3":
    // 밤하늘 + 휙 글자
    background(0x2b3446, 0x10141d, shadowBase: 0x0b0e14, shine: 0.10)
    streak(x: 150, y: 640, length: 250, thick: 26, alpha: 0.45)
    streak(x: 130, y: 520, length: 290, thick: 30, alpha: 0.6)
    streak(x: 170, y: 400, length: 220, thick: 24, alpha: 0.4)
    softShadow {
        let font = CTFontCreateWithName("AppleSDGothicNeo-Heavy" as CFString, 470, nil)
        let attr = NSAttributedString(string: "휙", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): rgb(0xf2f5f9),
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.translateBy(x: 590, y: 520)
        ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0))
        ctx.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
    endBackground()

case "n4":
    // 밤하늘 + 빠른 돋보기
    background(0x2b3446, 0x10141d, shadowBase: 0x0b0e14, shine: 0.10)
    streak(x: 150, y: 620, length: 250, thick: 34, alpha: 0.8)
    streak(x: 190, y: 545, length: 215, thick: 30, alpha: 0.6)
    streak(x: 230, y: 470, length: 180, thick: 26, alpha: 0.42)
    softShadow {
        let c = CGPoint(x: 590, y: 570), r: CGFloat = 145
        ctx.setStrokeColor(rgb(0xf2f5f9))
        ctx.setLineWidth(56)
        ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.setLineCap(.round)
        ctx.setLineWidth(78)
        let a = -CGFloat.pi / 4
        ctx.move(to: CGPoint(x: c.x + cos(a) * (r + 30), y: c.y + sin(a) * (r + 30)))
        ctx.addLine(to: CGPoint(x: c.x + cos(a) * (r + 140), y: c.y + sin(a) * (r + 140)))
        ctx.strokePath()
    }
    endBackground()

default:
    // C: 바람 — 끝이 말린 바람 줄기 세 개. c(처음 안)와 색 안 c1~c4
    let palettes: [String: (top: UInt32, bottom: UInt32, base: UInt32, stroke: UInt32, shine: CGFloat)] = [
        "c":  (0x2fd3c6, 0x2563d9, 0x1d4fb0, 0xffffff, 0.18),
        "c1": (0x2b3446, 0x10141d, 0x0b0e14, 0xf2f5f9, 0.10),   // 밤하늘(짙은 남색·검정)
        "c2": (0x4a4f9e, 0x1f2150, 0x161838, 0xffffff, 0.12),   // 차분한 남보라
        "c3": (0xf4f6f9, 0xd3dae3, 0xb8c1cc, 0x23324a, 0.40),   // 밝은 안개(회청색 바탕, 남색 선)
        "c4": (0x3d5a6c, 0x1b2b36, 0x13202a, 0xe8f1f5, 0.10),   // 짙은 청회색
    ]
    let p = palettes[variant] ?? palettes["c"]!
    background(p.top, p.bottom, shadowBase: p.base, shine: p.shine)
    softShadow {
        ctx.setStrokeColor(rgb(p.stroke))
        ctx.setLineCap(.round)
        func gust(y: CGFloat, from x0: CGFloat, to x1: CGFloat, curl: CGFloat, width: CGFloat, up: Bool) {
            ctx.setLineWidth(width)
            ctx.move(to: CGPoint(x: x0, y: y))
            ctx.addLine(to: CGPoint(x: x1, y: y))
            guard curl > 0 else { ctx.strokePath(); return }
            // 끝에서 위(또는 아래)로 말림
            let c = CGPoint(x: x1, y: up ? y + curl : y - curl)
            ctx.addArc(center: c, radius: curl, startAngle: up ? -.pi / 2 : .pi / 2, endAngle: up ? .pi : -.pi,
                       clockwise: !up)
            ctx.strokePath()
        }
        gust(y: 650, from: 230, to: 600, curl: 78, width: 56, up: true)
        gust(y: 512, from: 180, to: 700, curl: 0, width: 62, up: false)
        gust(y: 374, from: 270, to: 600, curl: 72, width: 52, up: false)
    }
    endBackground()
}

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
