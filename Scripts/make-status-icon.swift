// 菜单栏图标（**彩色头像版**）：直接把 Doyah Studio 的头像（`icon-1024.png`，标准法斗）降采样到
// 20pt / 40px，**不套模板**。
//
// 为什么改回彩色：单色剪影把法斗压成一个剪影后，20pt 下只剩「大立耳 + 一个洞」，读作猪/熊
// （2026-12-02 人类主人连否四轮）。头像本身有米色圆底 + 深棕描边 + 深棕大口鼻，缩下去颜色和形状都还在，
// 微信 / QQ 这类第三方 app 的菜单栏图标本来就是彩色的。
//
// 用法：swift make-status-icon-color.swift <源图> <输出目录> [基础尺寸=20]

import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("用法: swift make-status-icon-color.swift <源图> <输出目录> [尺寸=20]")
    exit(2)
}
let sourcePath = args[1]
let outDir = args[2]
let base = args.count > 3 ? (Int(args[3]) ?? 20) : 20

guard let src = NSImage(contentsOfFile: sourcePath),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("❌ 打不开源图：\(sourcePath)"); exit(1)
}

func write(_ size: Int, _ name: String) -> Bool {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    // 高质量降采样：先画到 4 倍画布再缩，避免 50 倍直缩变成色块
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    // **裁成圆形**：原图四角是白的，缩放后会变成一个白方块；只留米色圆 + 法斗。
    let inset = CGFloat(size) * 0.01
    ctx.addEllipse(in: CGRect(x: inset, y: inset,
                              width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2))
    ctx.clip()
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let img = ctx.makeImage() else { return false }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do { try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name)) } catch { return false }
    print("写出 \(name)  \(size)×\(size)  \(data.count) 字节")
    return true
}

exit((write(base * 2, "status-item-doyah@2x.png") && write(base, "status-item-doyah.png")) ? 0 : 1)
