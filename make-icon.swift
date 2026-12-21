// 画 CutCut 的图标：一段胶片被斜着剪开，前一段白、后一段黄。
// 用法：swiftc -O make-icon.swift -o /tmp/make-icon && /tmp/make-icon <输出文件夹>
// 会在输出文件夹里生成 AppIcon.iconset（各个尺寸的图）；再用
//   iconutil -c icns <输出文件夹>/AppIcon.iconset -o AppIcon.icns
// 合成图标文件。
// 故意不出 16、32 这两个最小的尺寸：新系统会给单独画的小图套一个灰框，
// 不给的话系统自己把大图缩小，反而干净。
import AppKit
import SwiftUI

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let white = CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)
let amber = CGColor(red: 0.91, green: 0.71, blue: 0.30, alpha: 1)      // 和软件里的暖黄一样
let dark = CGColor(red: 0.085, green: 0.085, blue: 0.095, alpha: 1)

/// 一个多边形，指定的角画成圆角。
func shape(_ points: [(CGFloat, CGFloat, CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    let n = points.count
    func p(_ i: Int) -> CGPoint { CGPoint(x: points[(i + n) % n].0, y: points[(i + n) % n].1) }
    let start = CGPoint(x: (p(0).x + p(1).x) / 2, y: (p(0).y + p(1).y) / 2)
    path.move(to: start)
    for i in 1...n {
        let radius = points[i % n].2
        if radius > 0 {
            path.addArc(tangent1End: p(i), tangent2End: p(i + 1), radius: radius)
        } else {
            path.addLine(to: p(i))
        }
    }
    path.closeSubpath()
    return path
}

/// 画一张 size×size 的图标。坐标先按 130 格的小方块来想（左上角是原点），再放大。
func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // 翻成左上角是原点
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024)

    // 底：苹果图标的规格，1024 里占 824 的圆角方块，下面一点点影子
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = Path(roundedRect: tile, cornerRadius: 185.4, style: .continuous).cgPath
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s / 1024), blur: 22 * s / 1024,
                  color: CGColor(gray: 0, alpha: 0.32))
    ctx.addPath(tilePath)
    ctx.setFillColor(dark)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [
        CGColor(red: 0.175, green: 0.175, blue: 0.185, alpha: 1),
        CGColor(red: 0.07, green: 0.07, blue: 0.078, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
    ctx.restoreGState()

    // 往下都按 130 格来画
    ctx.translateBy(x: 100, y: 100)
    ctx.scaleBy(x: 824 / 130, y: 824 / 130)

    // 胶片：上下各 top/bottom，剪口是一条斜线（每往下 1 格，往左 0.2 格）
    let top: CGFloat = 39, bottom: CGFloat = 91, lift: CGFloat = 5
    let leftCut: CGFloat = 62, rightCut: CGFloat = 74          // 两段在最上沿的剪口位置
    func cutX(_ base: CGFloat, _ y: CGFloat) -> CGFloat { base - 0.2 * (y - top) }
    let holeW: CGFloat = 7, holeH: CGFloat = 5.5, holeTop = top + 5, holeBottom = bottom - 5 - 5.5
    let winTop = top + 15, winBottom = bottom - 15, edge: CGFloat = 7

    func film(_ color: CGColor, dy: CGFloat, outline: CGPath, window: CGPath, holes: [CGFloat], cut: CGFloat, left: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: dy)
        ctx.addPath(outline)
        ctx.setFillColor(color)
        ctx.fillPath()
        // 画面和齿孔是「挖掉」的：露出底色
        ctx.setBlendMode(.destinationOut)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.addPath(window)
        ctx.fillPath()
        for y in [holeTop, holeBottom] {
            for x in holes {
                // 离剪口太近的齿孔不画
                let limitTop = cutX(cut, y), limitBottom = cutX(cut, y + holeH)
                let clear = left ? (x + holeW < min(limitTop, limitBottom) - 4)
                                 : (x > max(limitTop, limitBottom) + 4)
                guard clear else { continue }
                ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: holeW, height: holeH),
                                   cornerWidth: 1.4, cornerHeight: 1.4, transform: nil))
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }

    // 在底上直接挖会把底也挖穿，所以胶片画在单独的一层上
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    let holes = stride(from: CGFloat(19), through: 110, by: 12.4).map { $0 }
    film(white, dy: -lift,
         outline: shape([(13, top, 5), (cutX(leftCut, top), top, 0), (cutX(leftCut, bottom), bottom, 0), (13, bottom, 5)]),
         window: shape([(19, winTop, 2), (cutX(leftCut, winTop) - edge, winTop, 0),
                        (cutX(leftCut, winBottom) - edge, winBottom, 0), (19, winBottom, 2)]),
         holes: holes, cut: leftCut, left: true)
    film(amber, dy: lift,
         outline: shape([(cutX(rightCut, top), top, 0), (117, top, 5), (117, bottom, 5), (cutX(rightCut, bottom), bottom, 0)]),
         window: shape([(cutX(rightCut, winTop) + edge, winTop, 0), (111, winTop, 2),
                        (111, winBottom, 2), (cutX(rightCut, winBottom) + edge, winBottom, 0)]),
         holes: holes, cut: rightCut, left: false)
    ctx.endTransparencyLayer()
    return png(ctx)
}

func png(_ ctx: CGContext) -> Data {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (points, scale) in [(32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try draw(size: pixels).write(to: iconset.appendingPathComponent(name))
}
// 另外出一张大图，方便看
try draw(size: 1024).write(to: URL(fileURLWithPath: outDir).appendingPathComponent("图标大图.png"))
print("画好了：\(iconset.path)")
