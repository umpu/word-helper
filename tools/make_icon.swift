#!/usr/bin/env swift
//
// make_icon.swift — детерминированная генерация иконки Word Helper.
//
// Требования App Store (досье A4-1..A4-5): 1024×1024 px, квадрат, sRGB,
// непрозрачная (без альфа-канала), без ручных скруглений и без мелкого текста.
//
// Запуск:  swift tools/make_icon.swift <output.png>
//
// Рисуем геометрическую «W» толстыми штрихами (без шрифтов — результат не
// зависит от версии системы и метрик шрифта).

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let side = 1024

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make_icon.swift <output.png>\n".utf8))
    exit(2)
}
let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    fatalError("sRGB color space unavailable")
}

// noneSkipLast: пиксели RGB, альфа-канала в файле нет.
guard let ctx = CGContext(
    data: nil,
    width: side,
    height: side,
    bitsPerComponent: 8,
    bytesPerRow: side * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    fatalError("cannot create bitmap context")
}

let w = CGFloat(side)
let h = CGFloat(side)

// Фон: лёгкий вертикальный градиент от тёмно-синего к почти чёрному.
let bgTop = CGColor(srgbRed: 0.106, green: 0.122, blue: 0.157, alpha: 1.0)     // #1B1F28
let bgBottom = CGColor(srgbRed: 0.043, green: 0.047, blue: 0.059, alpha: 1.0)  // #0B0C0F
if let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [bgTop, bgBottom] as CFArray,
    locations: [0.0, 1.0]
) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: h),
        end: CGPoint(x: 0, y: 0),
        options: []
    )
}

// Мягкое свечение под литерой: тонкий градиент от акцента к прозрачности
// не нужен (нет альфы), поэтому — радиальный градиент поверх фона.
let glowInner = CGColor(srgbRed: 0.176, green: 0.404, blue: 0.518, alpha: 0.55)
let glowOuter = CGColor(srgbRed: 0.106, green: 0.122, blue: 0.157, alpha: 0.0)
if let glow = CGGradient(
    colorsSpace: colorSpace,
    colors: [glowInner, glowOuter] as CFArray,
    locations: [0.0, 1.0]
) {
    ctx.saveGState()
    ctx.setBlendMode(.normal)
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: w / 2, y: h * 0.47),
        startRadius: 0,
        endCenter: CGPoint(x: w / 2, y: h * 0.47),
        endRadius: w * 0.46,
        options: []
    )
    ctx.restoreGState()
}

// Литера W: геометрический зигзаг, толстые штрихи со скруглёнными стыками.
let strokeWidth = w * 0.105
let points = [
    CGPoint(x: w * 0.205, y: h * 0.335),
    CGPoint(x: w * 0.345, y: h * 0.690),
    CGPoint(x: w * 0.500, y: h * 0.455),
    CGPoint(x: w * 0.655, y: h * 0.690),
    CGPoint(x: w * 0.795, y: h * 0.335),
]

let letterColor = CGColor(srgbRed: 0.913, green: 0.949, blue: 0.976, alpha: 1.0) // #E9F2F9
ctx.setStrokeColor(letterColor)
ctx.setLineWidth(strokeWidth)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.beginPath()
ctx.addLines(between: points)
ctx.strokePath()

// Акцентная точка: маленький кружок акцентного цвета в правом верхнем углу
// литеры, чтобы иконка не была чисто монохромной.
let accent = CGColor(srgbRed: 0.286, green: 0.678, blue: 0.847, alpha: 1.0) // #49ADE8
ctx.setFillColor(accent)
let dotRadius = w * 0.022
ctx.fillEllipse(in: CGRect(
    x: w * 0.795 - dotRadius,
    y: h * 0.335 - dotRadius,
    width: dotRadius * 2,
    height: dotRadius * 2
))

guard let image = ctx.makeImage() else {
    fatalError("cannot make image")
}

guard let dest = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    UTType.png.identifier as CFString,
    1,
    nil
) else {
    fatalError("cannot create image destination")
}

let properties: [CFString: Any] = [
    kCGImagePropertyPNGDictionary: [:] as CFDictionary,
    kCGImagePropertyColorModel: kCGImagePropertyColorModelRGB,
    kCGImagePropertyProfileName: "sRGB IEC61966-2.1",
]
CGImageDestinationAddImage(dest, image, properties as CFDictionary)

guard CGImageDestinationFinalize(dest) else {
    fatalError("cannot write PNG")
}

print("wrote \(outputURL.path) (\(side)x\(side), sRGB, no alpha)")
