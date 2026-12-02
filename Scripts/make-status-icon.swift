// 菜单栏图标：**法斗剪影 + 镂空五官**（模板图）。
//
// 为什么放弃手绘和边缘线稿：
//   · 边缘线稿（Sobel）在 20pt 上是一撮碎线，认不出是狗；
//   · 手绘极简脸反复试到第四版仍读作猫/熊 —— 耳朵形状和比例靠手调不对。
// 换成「真实母版的剪影」：轮廓来自插画本身，一定像法斗；五官挖空，20pt 下靠明暗对比就能认。
//
// 做法：画到工作分辨率 → 从四角 flood fill 标记"外部背景"（深棕描边不可穿越）→
//      未标记 = 狗头实心；再把原图的深色五官（眼/鼻）挖空 → 圆形遮罩 → 输出。

import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("用法: swift make-status-icon-silhouette.swift <源图> <输出目录> [基础尺寸=20]")
    exit(2)
}
let sourcePath = args[1]
let outDir = args[2]
let base = args.count > 3 ? (Int(args[3]) ?? 20) : 20
let featureLum = args.count > 5 ? (Double(args[5]) ?? 80) : 80

guard let src = NSImage(contentsOfFile: sourcePath),
      let srcCG = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("❌ 打不开源图：\(sourcePath)"); exit(1)
}

let work = 512
var keepAlive: [CGContext] = []
func render(_ image: CGImage) -> UnsafeMutablePointer<UInt8>? {
    guard let ctx = CGContext(data: nil, width: work, height: work, bitsPerComponent: 8,
                              bytesPerRow: work * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let raw = ctx.data else { return nil }
    keepAlive.append(ctx)
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: work, height: work))
    return raw.bindMemory(to: UInt8.self, capacity: work * work * 4)
}

// ---- 取头部区域：先用暗像素包围盒裁紧（同线稿路径的做法） ----
guard let whole = render(srcCG) else { print("❌ 渲染失败"); exit(1) }
var minX = work, maxX = 0, minY = work, maxY = 0
for i in 0..<(work * work) {
    let o = i * 4
    let lum = 0.2126 * Double(whole[o]) + 0.7152 * Double(whole[o + 1]) + 0.0722 * Double(whole[o + 2])
    if lum < 190 {
        let x = i % work, y = i / work
        if x < minX { minX = x }; if x > maxX { maxX = x }
        if y < minY { minY = y }; if y > maxY { maxY = y }
    }
}
guard maxX > minX, maxY > minY else { print("❌ 没找到主体"); exit(1) }
let sxr = Double(srcCG.width) / Double(work)
let syr = Double(srcCG.height) / Double(work)
// **按头部取景**：母版是「头 + 前爪」，直接用整个包围盒居中会把耳朵挤出圆外、下巴拖一截。
// 头部约占包围盒上部 62% —— 以头部中心为裁剪框中心，框边长取宽度的 1.12 倍。
let headH = Double(maxY - minY + 1) * syr * 0.68
let headCenterY = Double(minY) * syr + headH / 2
let headCenterX = Double(minX + maxX + 1) / 2 * sxr
let sideBox = min(max(Double(maxX - minX + 1) * sxr, headH) * 1.12,
                  Double(min(srcCG.width, srcCG.height)))
func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { max(lo, min(v, hi)) }
let cx0 = clamp(headCenterX - sideBox / 2, 0, Double(srcCG.width) - sideBox)
let cy0 = clamp(headCenterY - sideBox / 2, 0, Double(srcCG.height) - sideBox)
guard let tight = srcCG.cropping(to: CGRect(x: cx0, y: cy0, width: sideBox, height: sideBox)) else {
    print("❌ 裁切失败"); exit(1)
}
print("取景：头部中心 (\(Int(headCenterX)), \(Int(headCenterY))) 边长 \(Int(sideBox))")

guard let px = render(tight) else { print("❌ 渲染失败"); exit(1) }

func lumAt(_ i: Int) -> Double {
    let o = i * 4
    return 0.2126 * Double(px[o]) + 0.7152 * Double(px[o + 1]) + 0.0722 * Double(px[o + 2])
}

// ---- 实心化：行/列扫描填充 ----
// flood fill 不可用：母版背景（米色圆底）与狗身（奶油色）亮度只差几个点，填充会从边缘穿进脸里，
// 结果只剩描边和耳朵 —— 上一版就是这样碎掉的。改用「每行 / 每列取最外侧暗像素之间填满」，
// 再取行列交集：头部是凸形，这个近似足够准，且不依赖背景色判定。
var dark = [Bool](repeating: false, count: work * work)
for i in 0..<(work * work) { dark[i] = lumAt(i) < 190 }

var rows = [Bool](repeating: false, count: work * work)
for y in 0..<work {
    var first = -1, last = -1
    for x in 0..<work where dark[y * work + x] { if first < 0 { first = x }; last = x }
    if first >= 0 { for x in first...last { rows[y * work + x] = true } }
}
var cols = [Bool](repeating: false, count: work * work)
for x in 0..<work {
    var first = -1, last = -1
    for y in 0..<work where dark[y * work + x] { if first < 0 { first = y }; last = y }
    if first >= 0 { for y in first...last { cols[y * work + x] = true } }
}
var solid = [Bool](repeating: false, count: work * work)
var bodyPixels = 0
for i in 0..<(work * work) {
    solid[i] = rows[i] && cols[i]
    if solid[i] { bodyPixels += 1 }
}
print("主体像素 \(bodyPixels)（\(String(format: "%.1f", Double(bodyPixels) * 100 / Double(work * work)))%）")

// ---- 垂直定位：内容在画布内**居中偏上** ----
// 人类主人 2026-12-02：「位置要稍微靠上面一点，就是上面留的区域多了」——
// 取景给的是头部中心，但剪影下半（下颌/脖子）让视觉重心偏下。这里按实心包围盒自动对中，
// 再往上抬 2%（菜单栏图标的视觉惯例是略偏上，不是几何居中）。
var yTop = work, yBottom = 0
for y in 0..<work {
    for x in 0..<work where solid[y * work + x] {
        if y < yTop { yTop = y }
        if y > yBottom { yBottom = y }
    }
}
let contentCenter = Double(yTop + yBottom) / 2
let targetCenter = Double(work) / 2 - Double(work) * 0.05
let shiftY = Int((contentCenter - targetCenter).rounded())   // >0 ⇒ 内容要往上搬
print("垂直定位：内容 \(yTop)…\(yBottom) 中心 \(Int(contentCenter)) → 目标 \(Int(targetCenter))，上移 \(shiftY)px")

// ---- 合成 alpha：主体实心（白）+ 深色五官挖空 + 圆形遮罩 ----
let center = Double(work) / 2
let radius = center * (args.count > 4 && args[4] == "0" ? 1.0 : 0.99)
let useCircle = args.count > 4 ? args[4] != "0" : true
var out = [UInt8](repeating: 0, count: work * work * 4)
var opaque = 0
for i in 0..<(work * work) {
    let x = i % work, y = i / work
    let dx = Double(x) + 0.5 - center
    let dy = Double(y) + 0.5 - center
    let inside = useCircle ? (dx * dx + dy * dy).squareRoot() <= radius : true
    let lum = lumAt(i)
    // 五官（眼珠 / 鼻孔 / 深棕描边内部）用更暗的阈值挖掉，露出菜单栏底色
    let sy2 = y + shiftY
    let insideSolid = sy2 >= 0 && sy2 < work ? solid[sy2 * work + x] : false
    let srcLum = sy2 >= 0 && sy2 < work ? lumAt(sy2 * work + x) : 255.0
    let isFeature = srcLum < featureLum
    let on = insideSolid && inside && !isFeature
    let o = i * 4
    let v: UInt8 = on ? 255 : 0
    out[o] = v; out[o + 1] = v; out[o + 2] = v; out[o + 3] = v
    if on { opaque += 1 }
}
print("不透明像素 \(opaque)（\(String(format: "%.1f", Double(opaque) * 100 / Double(work * work)))%）")

guard let provider = CGDataProvider(data: Data(out) as CFData),
      let art = CGImage(width: work, height: work, bitsPerComponent: 8, bitsPerPixel: 32,
                        bytesPerRow: work * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
    print("❌ 生成失败"); exit(1)
}

func write(_ size: Int, _ name: String) -> Bool {
    guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    c.interpolationQuality = .high
    c.draw(art, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let img = c.makeImage() else { return false }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do { try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name)) } catch { return false }
    print("写出 \(name)  \(size)×\(size)  \(data.count) 字节")
    return true
}

exit((write(base, "status-item-doyah.png") && write(base * 2, "status-item-doyah@2x.png")) ? 0 : 1)
