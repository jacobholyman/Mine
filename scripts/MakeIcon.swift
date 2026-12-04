#!/usr/bin/env swift
// EvSearch 앱 아이콘 생성기 — macOS 스타일: 그라데이션 라운드 정사각형 + 흰색 확대경.
// 실행: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift scripts/MakeIcon.swift
import AppKit
import CoreGraphics

let px: CGFloat = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: Int(px), height: Int(px), bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError(" CGContext 생성 실패")
}

// macOS 아이콘 문법: 캔버스를 가득 채우는 라운드 정사각형 (코너 반지름 ~22.37%)
let radius = px * 0.2237
let bgPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: px, height: px),
                    cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

// 대각선 그라데이션: 스카이 블루 → 블루 → 인디고
let grad = CGGradient(colorsSpace: cs, colors: [
    CGColor(red: 0.36, green: 0.78, blue: 1.00, alpha: 1),
    CGColor(red: 0.12, green: 0.47, blue: 0.95, alpha: 1),
    CGColor(red: 0.38, green: 0.22, blue: 0.86, alpha: 1),
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(grad,
                       start: CGPoint(x: 0, y: px),
                       end: CGPoint(x: px * 0.85, y: 0),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// 확대경 (흰색, 은은한 그림자)
let cx = px * 0.44, cy = px * 0.55, r = px * 0.20, lw = px * 0.075
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -px * 0.012),
              blur: px * 0.03,
              color: CGColor(red: 0, green: 0, blue: 0.25, alpha: 0.35))
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.setLineWidth(lw)
ctx.setLineCap(.round)
// 렌즈 원
ctx.addPath(CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r),
                   transform: nil))
ctx.strokePath()
// 손잡이: 원의 45°(우하향) 끝에서 밖으로
let angle = -Double.pi / 4
let startDist = r + lw * 0.35
let endDist = startDist + px * 0.16
ctx.move(to: CGPoint(x: cx + CGFloat(cos(angle)) * startDist,
                     y: cy + CGFloat(sin(angle)) * startDist))
ctx.addLine(to: CGPoint(x: cx + CGFloat(cos(angle)) * endDist,
                        y: cy + CGFloat(sin(angle)) * endDist))
ctx.strokePath()
ctx.restoreGState()

guard let cg = ctx.makeImage() else { fatalError("이미지 생성 실패") }
let rep = NSBitmapImageRep(cgImage: cg)
guard let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("PNG 인코딩 실패")
}
let outDir = URL(fileURLWithPath: "resources", isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let outURL = outDir.appendingPathComponent("Mine-1024.png")
try png.write(to: outURL)
print("아이콘 원본 생성: \(outURL.path)")