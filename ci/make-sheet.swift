#!/usr/bin/env swift
// Build a compact labeled contact sheet from xcresult screenshot attachments.
// Usage: swift ci/make-sheet.swift <screenshots_dir> <output_dir> [tile_height] [cols]

import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct ManifestEntry: Decodable {
    struct Attachment: Decodable {
        let exportedFileName: String?
        let suggestedHumanReadableName: String?
    }
    let attachments: [Attachment]?
}

struct Shot {
    let label: String
    let fileName: String
    let image: CGImage
}

func cleanLabel(_ raw: String) -> String {
    // Strip xcresult suffix like `_0_<UUID>.png`
    if let regex = try? NSRegularExpression(pattern: #"_\d+_[0-9A-Fa-f-]+(\.[A-Za-z0-9]+)?$"#) {
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let stripped = regex.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        if !stripped.isEmpty { return stripped }
    }
    return (raw as NSString).deletingPathExtension
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("usage: swift ci/make-sheet.swift <screenshots_dir> <output_dir> [tile_height] [cols]\n", stderr)
    exit(2)
}

let inDir = URL(fileURLWithPath: args[1], isDirectory: true)
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
let tileHeight = args.count >= 4 ? (Int(args[3]) ?? 480) : 480
let maxCols = args.count >= 5 ? (Int(args[4]) ?? 4) : 4

let manifestURL = inDir.appendingPathComponent("manifest.json")
guard FileManager.default.fileExists(atPath: manifestURL.path) else {
    print("make-sheet: no manifest.json in \(inDir.path); skipping")
    exit(0)
}

let data = try Data(contentsOf: manifestURL)
let entries = try JSONDecoder().decode([ManifestEntry].self, from: data)

var shots: [Shot] = []
for entry in entries {
    for att in entry.attachments ?? [] {
        guard let fileName = att.exportedFileName else { continue }
        let lower = fileName.lowercased()
        guard lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") else { continue }
        let fileURL = inDir.appendingPathComponent(fileName)
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
        let label = cleanLabel(att.suggestedHumanReadableName ?? fileName)
        shots.append(Shot(label: label, fileName: fileName, image: img))
    }
}

shots.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending }

guard !shots.isEmpty else {
    print("make-sheet: 0 image attachments found; skipping")
    exit(0)
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let first = shots[0].image
let aspect = Double(first.width) / Double(max(1, first.height))
let tileWidth = max(120, Int((Double(tileHeight) * aspect).rounded()))
let headerHeight = 32
let pad = 12
let cols = min(maxCols, shots.count)
let rows = (shots.count + cols - 1) / cols

let canvasW = cols * tileWidth + (cols + 1) * pad
let canvasH = rows * (tileHeight + headerHeight) + (rows + 1) * pad

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: canvasW,
    height: canvasH,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("make-sheet: failed to create CGContext\n", stderr)
    exit(1)
}

// Background (#18181B)
ctx.setFillColor(red: 0.094, green: 0.094, blue: 0.106, alpha: 1.0)
ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
ctx.interpolationQuality = .high

let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 14, nil)
let white = CGColor(colorSpace: colorSpace, components: [0.96, 0.96, 0.97, 1.0])!

var indexLines: [String] = []
for (idx, shot) in shots.enumerated() {
    let col = idx % cols
    let row = idx / cols
    let x = pad + col * (tileWidth + pad)
    // CoreGraphics origin is bottom-left; row 0 is at the top.
    let topY = canvasH - pad - row * (tileHeight + headerHeight + pad)
    let imgY = topY - headerHeight - tileHeight

    // Label bar (#27272A)
    ctx.setFillColor(red: 0.153, green: 0.153, blue: 0.165, alpha: 1.0)
    ctx.fill(CGRect(x: x, y: topY - headerHeight, width: tileWidth, height: headerHeight))

    // Label text
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTForegroundColorAttributeName: white,
    ]
    let attrStr = CFAttributedStringCreate(nil, shot.label as CFString, attrs as CFDictionary)!
    let line = CTLineCreateWithAttributedString(attrStr)
    ctx.saveGState()
    ctx.clip(to: CGRect(x: x + 6, y: topY - headerHeight, width: tileWidth - 12, height: headerHeight))
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x + 8, y: topY - headerHeight + 10)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    // Screenshot image
    ctx.draw(shot.image, in: CGRect(x: x, y: imgY, width: tileWidth, height: tileHeight))
    indexLines.append("\(shot.label)\t\(shot.fileName)\t\(shot.image.width)x\(shot.image.height)")
}

guard let outImage = ctx.makeImage() else {
    fputs("make-sheet: failed to finalize image\n", stderr)
    exit(1)
}

let sheetURL = outDir.appendingPathComponent("sheet.png")
guard let dest = CGImageDestinationCreateWithURL(sheetURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fputs("make-sheet: failed to create PNG destination\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, outImage, nil)
guard CGImageDestinationFinalize(dest) else {
    fputs("make-sheet: failed to write PNG\n", stderr)
    exit(1)
}

let indexURL = outDir.appendingPathComponent("index.txt")
// Also into the job log: UI tests carry measured values in shot names.
print(indexLines.joined(separator: "\n"))
try (indexLines.joined(separator: "\n") + "\n").write(to: indexURL, atomically: true, encoding: .utf8)

let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: sheetURL.path)[.size] as? Int) ?? 0
print("make-sheet: \(shots.count) shots -> \(sheetURL.path) (\(canvasW)x\(canvasH), \(sizeBytes / 1024) KB)")
