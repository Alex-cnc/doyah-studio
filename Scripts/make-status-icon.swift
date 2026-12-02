// 从法斗母版生成 **macOS 菜单栏 template 图标**（圆形 + 单色线稿）。
//
// 踩过的三个坑（都在这里解决）：
//  ① 亮度阈值会把大块深棕口鼻整片填白 → 缩到 18pt 是一块色块 ⇒ 必须用**边缘检测**（Sobel）。
//  ② CGContext 的像素缓冲不能用 Swift 数组 `&arr` 传（第一版生成出来全空）。
//  ③ 母版四周有留白（米色圆底 + 白角），直接缩会比菜单栏其它图标小一圈；
//     而在「线稿 mask 上」放大又会让线条变粗糊成一团 ⇒ 必须**先裁紧源图**再取线稿。
//
// 流程：整图粗检测得头部包围盒（比例）→ 按该比例裁源图（含 6% 留白）→
//      画到工作分辨率 → Sobel → 膨胀 N 轮 → 圆形遮罩 → 输出两档。
//
// 用法：swift make-status-icon.swift <源图> <输出目录> [膨胀轮数=1] [边缘阈值=60] [基础尺寸=20]

import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("用法: swift make-status-icon.swift <源图> <输出目录> [膨胀轮数] [边缘阈值] [基础尺寸]")
    exit(2)
}
let sourcePath = args[1]
let outDir = args[2]
let fattenRounds = args.count > 3 ? (Int(args[3]) ?? 1) : 1
let edgeThreshold = args.count > 4 ? (Double(args[4]) ?? 60) : 60
let baseSize = args.count > 5 ? (Int(args[5]) ?? 20) : 20

guard let src = NSImage(contentsOfFile: sourcePath),
      let srcCG = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("❌ 打不开源图：\(sourcePath)"); exit(1)
}

let work = 512

/// 画到 work×work 的 RGBA 缓冲，返回可读指针。
/// **ctx 必须保活**：CGContext 一释放，它分配的像素内存就失效（第一版直接段错误 139）。
var keepAlive: [CGContext] = []
func render(_ image: CGImage) -> UnsafeMutablePointer<UInt8>? {
    guard let ctx = CGContext(data: nil, width: work, height: work,
                              bitsPerComponent: 8, bytesPerRow: work * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let raw = ctx.data else { return nil }
    keepAlive.append(ctx)
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: work, height: work))
    return raw.bindMemory(to: UInt8.self, capacity: work * work * 4)
}

/// Sobel 边缘 → bool mask。
func edges(_ px: UnsafeMutablePointer<UInt8>, threshold: Double) -> [Bool] {
    var gray = [Double](repeating: 0, count: work * work)
    for i in 0..<(work * work) {
        let o = i * 4
        gray[i] = 0.2126 * Double(px[o]) + 0.7152 * Double(px[o + 1]) + 0.0722 * Double(px[o + 2])
    }
    var mask = [Bool](repeating: false, count: work * work)
    for y in 1..<(work - 1) {
        for x in 1..<(work - 1) {
            let i = y * work + x
            let gx = gray[i + 1] - gray[i - 1]
            let gy = gray[i + work] - gray[i - work]
            if (gx * gx + gy * gy).squareRoot() > threshold { mask[i] = true }
        }
    }
    return mask
}

func dilate(_ m: [Bool], radius: Int) -> [Bool] {
    guard radius > 0 else { return m }
    var out = m
    for y in 0..<work {
        for x in 0..<work where !m[y * work + x] {
            var hit = false
            for dy in -radius...radius where !hit {
                for dx in -radius...radius {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < work, ny >= 0, ny < work else { continue }
                    if m[ny * work + nx] { hit = true; break }
                }
            }
            if hit { out[y * work + x] = true }
        }
    }
    return out
}

// ---- 第一遍：整图粗检测，得到头部包围盒（相对比例） ----
guard let whole = render(srcCG) else { print("❌ 渲染失败"); exit(1) }
let coarse = edges(whole, threshold: edgeThreshold)
var minX = work, maxX = 0, minY = work, maxY = 0
for y in 0..<work {
    for x in 0..<work where coarse[y * work + x] {
        if x < minX { minX = x }; if x > maxX { maxX = x }
        if y < minY { minY = y }; if y > maxY { maxY = y }
    }
}
guard maxX > minX, maxY > minY else { print("❌ 没检测到主体（全图无边缘）"); exit(1) }

// 像素坐标（左上原点）→ 源图坐标（CGImage 用左上原点裁切）
let sx = Double(srcCG.width) / Double(work)
let sy = Double(srcCG.height) / Double(work)
let pad = 0.06
let boxW = Double(maxX - minX + 1) * sx
let boxH = Double(maxY - minY + 1) * sy
let boxX = Double(minX) * sx - boxW * pad
let boxY = Double(minY) * sy - boxH * pad
let sideLen = max(boxW, boxH) * (1 + pad * 2)
let cropSide = min(sideLen, Double(min(srcCG.width, srcCG.height)))
let cropX = max(0, min(boxX - (cropSide - boxW) / 2, Double(srcCG.width) - cropSide))
let cropY = max(0, min(boxY - (cropSide - boxH) / 2, Double(srcCG.height) - cropSide))

guard let tight = srcCG.cropping(to: CGRect(x: cropX, y: cropY, width: cropSide, height: cropSide)) else {
    print("❌ 裁紧失败"); exit(1)
}
print("头部包围盒 \(Int(boxW))×\(Int(boxH))（整图 \(srcCG.width)×\(srcCG.height)）→ 裁 \(Int(cropSide))²")

// ---- 第二遍：裁紧后的图 → 线稿 ----
guard let tightPx = render(tight) else { print("❌ 渲染失败"); exit(1) }
var mask = edges(tightPx, threshold: edgeThreshold)
for _ in 0..<max(0, fattenRounds) { mask = dilate(mask, radius: 1) }
let edgeCount = mask.filter { $0 }.count
print("边缘像素 \(edgeCount) / \(work * work)（\(String(format: "%.1f", Double(edgeCount) * 100 / Double(work * work)))%）")

// ---- 圆形遮罩 + 写 alpha（premultipliedLast：透明像素 RGB 必须归零） ----
let center = Double(work) / 2
let radius = center * 0.97
var opaque = 0
var out = [UInt8](repeating: 0, count: work * work * 4)
for y in 0..<work {
    for x in 0..<work {
        let i = y * work + x
        let dx = Double(x) + 0.5 - center
        let dy = Double(y) + 0.5 - center
        let inside = (dx * dx + dy * dy).squareRoot() <= radius
        let on = mask[i] && inside
        let o = i * 4
        let v: UInt8 = on ? 255 : 0
        out[o] = v; out[o + 1] = v; out[o + 2] = v; out[o + 3] = v
        if on { opaque += 1 }
    }
}
print("不透明像素 \(opaque)（\(String(format: "%.1f", Double(opaque) * 100 / Double(work * work)))%）")

guard let provider = CGDataProvider(data: Data(out) as CFData),
      let lineArt = CGImage(width: work, height: work, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: work * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent) else {
    print("❌ 生成线稿失败"); exit(1)
}

func write(_ size: Int, _ name: String) -> Bool {
    guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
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

let ok = write(baseSize, "status-item-doyah.png") && write(baseSize * 2, "status-item-doyah@2x.png")
exit(ok ? 0 : 1)
