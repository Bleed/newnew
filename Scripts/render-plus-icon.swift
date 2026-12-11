// Renders newnew+'s icon: swift Scripts/render-plus-icon.swift <output.png>
// Then copy it to Plus/Assets.xcassets/PlusIcon.appiconset/icon-1024.png.
// newnew's icon (render-app-icon.swift) with a mint "+" after the second "new".

import AppKit

// As Atelier's icon, reversed: dotted letters on a dot matrix, straight on black, no border, no
// shadow. "new" over "new", in the lower-case 5×7 face the app uses (rows 2–6 of each glyph),
// on a square grid of faint dots; the letters are almost white.
//
// iOS gets full-bleed square artwork, masked by the system; the grid keeps a margin so no dot
// is cut by the rounded corners.
let glyphs: [Character: [String]] = [
  "n": ["10110", "11001", "10001", "10001", "10001"],
  "e": ["01110", "10001", "11111", "10000", "01110"],
  "w": ["10001", "10001", "10101", "10101", "01010"],
  "+": ["00100", "00100", "11111", "00100", "00100"],
]
let lines = ["new", "new+"]

/// Lit cells: each line is its glyphs with one blank column between, the lines one blank row
/// apart, centred on an n × n grid.
nonisolated(unsafe) var plus = Set<[Int]>()

func litCells(gridSize n: Int) -> Set<[Int]> {
  let width = lines.map { $0.count * 6 - 1 }.max()!
  let height = lines.count * 6 - 1
  let left = (n - width) / 2, top = (n - height) / 2
  var cells = Set<[Int]>()
  for (lineIndex, line) in lines.enumerated() {
    for (glyphIndex, character) in line.enumerated() {
      for (row, bits) in glyphs[character]!.enumerated() {
        for (column, bit) in bits.enumerated() where bit == "1" {
          let cell = [top + lineIndex * 6 + row, left + glyphIndex * 6 + column]
          cells.insert(cell)
          if character == "+" { plus.insert(cell) }
        }
      }
    }
  }
  return cells
}

func render(size: CGFloat, to path: String) {
  let px = Int(size)
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  let ctx = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.current = ctx
  let cg = ctx.cgContext
  let tile = CGRect(x: 0, y: 0, width: size, height: size)
  cg.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
  cg.fill(tile)
  // The dots keep clear of the mask's rounded corners.
  let field = tile.insetBy(dx: size * 0.09, dy: size * 0.09)

  // 23 columns of letters ("new+") and 11 rows (two lines), on a 25 × 25 grid.
  let n = 25
  let lit = litCells(gridSize: n)
  let pitch = field.width / CGFloat(n)
  let dot = pitch * 0.82
  // The app's dark-mode ink (0xF5F5F5) and its unlit dots (ink at 14 %, a touch more than on
  // white so they still read on black).
  let ink = CGColor(red: 0.961, green: 0.961, blue: 0.961, alpha: 1)
  let faint = CGColor(red: 1, green: 1, blue: 1, alpha: 0.14)
  // Swiss.mint (0x7FD6B0).
  let mint = CGColor(red: 0x7F / 255.0, green: 0xD6 / 255.0, blue: 0xB0 / 255.0, alpha: 1)
  for row in 0..<n {
    for column in 0..<n {
      cg.setFillColor(plus.contains([row, column]) ? mint : lit.contains([row, column]) ? ink : faint)
      let x = field.minX + (CGFloat(column) + 0.5) * pitch - dot / 2
      let y = field.maxY - (CGFloat(row) + 0.5) * pitch - dot / 2
      cg.fillEllipse(in: CGRect(x: x, y: y, width: dot, height: dot))
    }
  }
  NSGraphicsContext.restoreGraphicsState()
  // Saved opaque: App Store Connect rejects an app icon with an alpha channel.
  let opaque = CGContext(
    data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  opaque.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: px, height: px))
  let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, opaque.makeImage()!, nil)
  CGImageDestinationFinalize(destination)
}

render(size: 1024, to: CommandLine.arguments[1])
