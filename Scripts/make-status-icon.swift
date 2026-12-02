// 从法斗母版生成 **macOS 菜单栏 template 图标**（圆形 + 单色线稿）。
//
// 关键实现细节（第一版踩过）：CGContext 的像素缓冲**不能用 Swift 数组的 &arr 传**——
// 那个地址只在调用期间有效，之后读 arr 拿到的是未定义内容（第一次生成出来是空白）。
// 这里用 data: nil 让 CoreGraphics 自己分配，再通过 ctx.data 读写。

import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("用法: swift gen-status-icon.swift <源图> <输出目录>")
    exit(2)
}
let sourcePath = args[1]
let outDir = args[2]

guard let src = NSImage(contentsOfFile: sourcePath),
      let srcCG = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("❌ 打不开源图：\(sourcePath)"); exit(1)
}

let side = min(srcCG.width, srcCG.height)
guard let cropped = srcCG.cropping(to: CGRect(x: (srcCG.width - side) / 2,
                                              y: (srcCG.height - side) / 2,
                                              width: side, height: side)) else {
    print("❌ 裁切失败"); exit(1)
}

let work = 384
guard let ctx = CGContext(data: nil, width: work, height: work,
                          bitsPerComponent: 8, bytesPerRow: work * 4,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let raw = ctx.data else {
    print("❌ 建不了位图上下文"); exit(1)
}
ctx.interpolationQuality = .high
ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: work, height: work))

let px = raw.bindMemory(to: UInt8.self, capacity: work * work * 4)

// ---- 线稿提取：**边缘检测**（Sobel），不是亮度阈值 ----
// 亮度阈值会把法斗的大块深色口鼻整片当成"线"，缩到 18pt 就是一团白块；
// 边缘检测只留轮廓与五官的边，内部平坦区域保持透明 —— 这才是线稿。
var gray = [Double](repeating: 0, count: work * work)
for i in 0..<(work * work) {
    let o = i * 4
    gray[i] = 0.2126 * Double(px[o]) + 0.7152 * Double(px[o + 1]) + 0.0722 * Double(px[o + 2])
}
var mask = [Bool](repeating: false, count: work * work)
let edgeThreshold = Double(args.count > 4 ? (Double(args[4]) ?? 60) : 60)
for y in 1..<(work - 1) {
    for x in 1..<(work - 1) {
        let i = y * work + x
        let gx = gray[i + 1] - gray[i - 1]
        let gy = gray[i + work] - gray[i - work]
        if (gx * gx + gy * gy).squareRoot() > edgeThreshold { mask[i] = true }
    }
}
let edgeCount = mask.filter { $0 }.count
print("边缘像素 \(edgeCount) / \(work * work)（\(String(format: "%.1f", Double(edgeCount) * 100 / Double(work * work)))%）")

// ---- 膨胀：线条加粗，18pt 下才看得见 ----
func dilate(_ m: [Bool], _ w: Int, _ h: Int, radius: Int) -> [Bool] {
    var out = m
    for y in 0..<h {
        for x in 0..<w where !m[y * w + x] {
            var hit = false
            for dy in -radius...radius where !hit {
                for dx in -radius...radius {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
                    if m[ny * w + nx] { hit = true; break }
                }
            }
            if hit { out[y * w + x] = true }
        }
    }
    return out
}
let fatten = args.count > 3 ? (Int(args[3]) ?? 1) : 1
for _ in 0..<max(0, fatten) { mask = dilate(mask, work, work, radius: 1) }

// ---- 圆形遮罩 + 写 alpha ----
let center = Double(work) / 2
let radius = center * 0.96
var opaque = 0
for y in 0..<work {
    for x in 0..<work {
        let i = y * work + x
        let dx = Double(x) + 0.5 - center
        let dy = Double(y) + 0.5 - center
        let inside = (dx * dx + dy * dy).squareRoot() <= radius
        let on = mask[i] && inside
        let o = i * 4
        // 预乘 alpha：透明像素的 RGB 必须归零，否则 CGImage 会把它当异常数据处理。
        let v: UInt8 = on ? 255 : 0
        px[o] = v; px[o + 1] = v; px[o + 2] = v
        px[o + 3] = v
        if on { opaque += 1 }
    }
}
print("不透明像素 \(opaque)（\(String(format: "%.1f", Double(opaque) * 100 / Double(work * work)))%）")

// 直接从缓冲建图（不走 ctx.makeImage()：那条路读回的是绘制期快照）。
guard let provider = CGDataProvider(data: Data(bytes: raw, count: work * work * 4) as CFData),
      let lineArt = CGImage(width: work, height: work,
                            bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: work * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent) else {
    print("❌ 生成线稿失败"); exit(1)
}

func write(_ size: Int, _ name: String) -> Bool {
    guard let c = CGContext(data: nil, width: size, height: size,
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    c.interpolationQuality = .high
    c.draw(lineArt, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let img = c.makeImage() else { return false }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do { try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name)) } catch { return false }
    print("写出 \(name)  \(size)×\(size)  \(data.count) 字节")
    return true
}

let ok = write(18, "status-item-doyah.png") && write(36, "status-item-doyah@2x.png")
exit(ok ? 0 : 1)
