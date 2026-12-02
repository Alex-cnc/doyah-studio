// 菜单栏图标：从插画母版提**法斗剪影**（含大立耳）+ 挖空五官。
//
// 为什么换到 flood fill：前几版用「行 / 列扫描填充」求实心，那等于对每行每列取凸包 —— 耳朵被
// 压成头顶两个小疙瘩（人类主人：「耳朵不突出」「像猪头」）。耳朵的正确形状只能靠**暗描边当墙**
// 灌水得到：从画布四边灌，灌不进的地方就是狗（含耳内那块浅色的「耳窝」）。
// 早期 flood fill 失败是因为没加粗描边墙（抗锯齿会留 1px 缝，一灌就穿进脸里）—— 现在先膨胀。
//
// 用法：swift make-status-icon-flood.swift <源图> <输出目录> [尺寸=20] [挖洞阈值=175]

import AppKit
import CoreGraphics
import Foundation

func arg(_ i: Int, _ d: Int) -> Int { CommandLine.arguments.count > i ? (Int(CommandLine.arguments[i]) ?? d) : d }
let sourcePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let outDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "."
let base = arg(3, 20)
let darkThreshold = arg(4, 175)

guard !sourcePath.isEmpty, let src = NSImage(contentsOfFile: sourcePath),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("❌ 打不开源图：\(sourcePath)"); exit(1)
}

let W = 512
var buf = [UInt8](repeating: 0, count: W * W * 4)
guard let ctx = CGContext(data: &buf, width: W, height: W, bitsPerComponent: 8, bytesPerRow: W * 4,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.interpolationQuality = .high
ctx.setShouldAntialias(true)
// **整张母版铺满**（母版是方形、狗居中；不做取景，避免切耳）
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: W))

@inline(__always) func lum(_ i: Int) -> Double {
    let r = Double(buf[i]), g = Double(buf[i + 1]), b = Double(buf[i + 2])
    return 0.299 * r + 0.587 * g + 0.114 * b
}
@inline(__always) func px(_ x: Int, _ y: Int) -> Int { (y * W + x) * 4 }

var dark = [Bool](repeating: false, count: W * W)
var darkCount = 0
for y in 0..<W {
    for x in 0..<W {
        if lum(px(x, y)) < Double(darkThreshold) { dark[y * W + x] = true; darkCount += 1 }
    }
}
print("暗像素 \(darkCount) / \(W * W)（\(String(format: "%.1f", Double(darkCount) / Double(W * W) * 100))%）")

// ① 描边墙：暗像素膨胀 3 轮（补抗锯齿留下的 1px 缝，flood 才不会穿进脸里）
var wall = dark
for _ in 0..<3 {
    var next = wall
    for y in 0..<W {
        for x in 0..<W where wall[y * W + x] {
            for dy in -1...1 { for dx in -1...1 {
                let nx = x + dx, ny = y + dy
                if nx >= 0, nx < W, ny >= 0, ny < W { next[ny * W + nx] = true }
            } }
        }
    }
    wall = next
}

// ② 从四边灌水：能灌到的 = 画布背景（墙外），灌不到的 = 狗（含耳窝）
var outside = [Bool](repeating: false, count: W * W)
var stack: [Int] = []
for x in 0..<W { for y in [0, W - 1] { stack.append(y * W + x) } }
for y in 0..<W { for x in [0, W - 1] { stack.append(y * W + x) } }
while let p = stack.popLast() {
    if outside[p] || wall[p] { continue }
    outside[p] = true
    let x = p % W, y = p / W
    if x > 0 { stack.append(p - 1) }
    if x < W - 1 { stack.append(p + 1) }
    if y > 0 { stack.append(p - W) }
    if y < W - 1 { stack.append(p + W) }
}
var solid = [Bool](repeating: false, count: W * W)
var solidCount = 0
for i in 0..<(W * W) where !outside[i] { solid[i] = true; solidCount += 1 }
print("主体 \(solidCount)（\(String(format: "%.1f", Double(solidCount) / Double(W * W) * 100))%）")

// ③ 只留主体里最大的连通块（去掉描边外侧的碎屑）
var seen = [Bool](repeating: false, count: W * W)
var best: [Int] = []
for start in 0..<(W * W) where solid[start] && !seen[start] {
    var comp: [Int] = [], st = [start]
    seen[start] = true
    while let p = st.popLast() {
        comp.append(p)
        let x = p % W, y = p / W
        var nb: [Int] = []
        if x > 0 { nb.append(p - 1) }
        if x < W - 1 { nb.append(p + 1) }
        if y > 0 { nb.append(p - W) }
        if y < W - 1 { nb.append(p + W) }
        for q in nb where solid[q] && !seen[q] { seen[q] = true; st.append(q) }
    }
    if comp.count > best.count { best = comp }
}
var keep = [Bool](repeating: false, count: W * W)
for p in best { keep[p] = true }
print("最大连通块 \(best.count)")

// ④ 主体的包围盒 → 垂直居中偏上（菜单栏图标视觉重心略高）
var minX = W, maxX = 0, minY = W, maxY = 0
for p in best {
    let x = p % W, y = p / W
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
}
let cx = Double(minX + maxX) / 2, cy = Double(minY + maxY) / 2
let halfW = Double(max(maxX - minX, maxY - minY)) / 2 * 1.04 + 4
let targetCy = Double(W) / 2 - Double(W) * 0.02
print("包围盒 \(maxX - minX + 1)×\(maxY - minY + 1) 中心 (\(Int(cx)),\(Int(cy))) → 目标 cy \(Int(targetCy))")

// ⑤ 五官：只在**主体内部**的暗像素里挖（离轮廓 ≥ 12px），这样描边本身不会被挖掉
var erode = keep
for _ in 0..<12 {
    var next = erode
    for y in 1..<(W - 1) {
        for x in 1..<(W - 1) where erode[y * W + x] {
            if !erode[y * W + x - 1] || !erode[y * W + x + 1] || !erode[(y - 1) * W + x] || !erode[(y + 1) * W + x] {
                next[y * W + x] = false
            }
        }
    }
    erode = next
}

/// 先在源分辨率（W×W）合成一张 RGBA，再**高质量缩放**到目标尺寸 ——
/// 直接按目标像素逐个 fill 会因 step 小于 1 像素而整体半透明（2026-12-02 实测灰蒙蒙）。
func composed() -> CGImage? {
    let bytes = W * W * 4
    let raw = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes)
    raw.initialize(repeating: 0, count: bytes)
    for y in 0..<W {
        for x in 0..<W {
            let i = y * W + x
            guard keep[i] else { continue }
            let hole = dark[i] && erode[i]
            let o = i * 4
            if hole { continue }                       // 五官：留透明
            raw[o] = 255; raw[o + 1] = 255; raw[o + 2] = 255; raw[o + 3] = 255
        }
    }
    let provider = CGDataProvider(data: Data(bytes: raw, count: bytes) as CFData)
    raw.deallocate()
    guard let provider else { return nil }
    return CGImage(width: W, height: W, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4,
                   space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

func render(_ size: Int) -> CGContext? {
    guard let full = composed(),
          let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.interpolationQuality = .high
    c.setShouldAntialias(true)
    // 用变换把「源图包围盒中心」对齐到「画布中心（偏上 2%）」——
    // 直接算 rect 很容易把 y 方向搞反（2026-12-02 出过图标跑到左下角）。
    let scale = Double(size) / (2 * halfW)
    c.saveGState()
    c.translateBy(x: Double(size) / 2, y: Double(size) / 2 - Double(size) * 0.02)
    c.scaleBy(x: scale, y: scale)
    c.translateBy(x: -cx, y: -(Double(W) - cy))     // CG 的 y 向上 ⇒ 源 y 要翻过来
    c.draw(full, in: CGRect(x: 0, y: 0, width: Double(W), height: Double(W)))
    c.restoreGState()
    return c
}

func write(_ size: Int, _ name: String) -> Bool {
    guard let c = render(size), let img = c.makeImage() else { return false }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do { try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name)) } catch { return false }
    print("写出 \(name)  \(size)×\(size)  \(data.count) 字节")
    return true
}

exit((write(base * 2, "status-item-doyah@2x.png") && write(base, "status-item-doyah.png")) ? 0 : 1)
