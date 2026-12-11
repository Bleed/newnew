// Renders newnew+'s icon: swift Scripts/render-plus-icon.swift <output.png>
// Then copy it to Plus/Assets.xcassets/PlusIcon.appiconset/icon-1024.png.
//
// newnew's icon in the block face (`BlockFont`, Design/TopFaces.swift): NEW over NEW, near-white
// on black, letters stretched a third taller and the lines as far apart as the letters, in the
// same place and size. Here the second line is NEW+, condensed to the same width the way
// `BlockText` fits a longer word (letters and gaps narrower, slits kept one thickness); the +
// is a block glyph of its own, a square with its corners cut away. Opaque, no alpha: the App
// Store refuses icons with one.

import AppKit

enum Cut {
  case rect(CGFloat, CGFloat, CGFloat, CGFloat)
  case across(CGFloat, CGFloat, CGFloat)
  case down(CGFloat, CGFloat, CGFloat)
}

// The cuts of BlockFont's N, E and W (keep in step with TopFaces.swift), and a +.
let glyphs: [Character: [Cut]] = [
  "N": [.down(6, 0, 6), .down(4, 4, 10)],
  "E": [.across(3.3, 4, 10), .across(6.7, 4, 10)],
  "W": [.down(3.3, 0, 6), .down(6.7, 0, 6)],
]
/// The +: arms 3.2 units wide, the one across made as thick on screen as the one down.
func plus(stretchX: CGFloat) -> [Cut] {
  let half = 1.6 * stretchX / stretchY
  return [.rect(0, 0, 3.4, 5 - half), .rect(6.6, 0, 10, 5 - half), .rect(0, 5 + half, 3.4, 10), .rect(6.6, 5 + half, 10, 10)]
}
let slit: CGFloat = 0.5, gap: CGFloat = 1.2, stretchY: CGFloat = 4 / 3
let lines = ["NEW", "NEW+"]

/// A cut edge on the cell's edge runs past it.
func past(_ v: CGFloat) -> CGFloat { v <= 0 ? -1 : v >= 10 ? 11 : v }

/// One glyph in cell units (10 × 10), stretched `stretchX` across and `stretchY` down, slits
/// kept `slit` thick.
func glyph(_ character: Character, stretchX: CGFloat) -> CGPath {
  let cuts = CGMutablePath()
  let across = slit / stretchY, down = slit / stretchX
  for cut in character == "+" ? plus(stretchX: stretchX) : glyphs[character]! {
    switch cut {
    case .rect(let x0, let y0, let x1, let y1):
      cuts.addRect(CGRect(x: past(x0), y: past(y0), width: past(x1) - past(x0), height: past(y1) - past(y0)))
    case .across(let y, let x0, let x1):
      cuts.addRect(CGRect(x: past(x0), y: y - across / 2, width: past(x1) - past(x0), height: across))
    case .down(let x, let y0, let y1):
      cuts.addRect(CGRect(x: x - down / 2, y: past(y0), width: down, height: past(y1) - past(y0)))
    }
  }
  let block = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
  var stretch = CGAffineTransform(scaleX: stretchX, y: stretchY)
  return block.subtracting(cuts).copy(using: &stretch)!
}

func render(size: CGFloat, to path: String) {
  let px = Int(size)
  let cg = CGContext(
    data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  cg.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
  cg.fill(CGRect(x: 0, y: 0, width: size, height: size))
  // Flip so y runs down, as the face is drawn.
  cg.translateBy(x: 0, y: size)
  cg.scaleBy(x: 1, y: -1)

  func natural(_ line: String) -> CGFloat { CGFloat(line.count) * 10 + gap * CGFloat(line.count - 1) }
  // Every line as wide as NEW: newnew's icon puts it across 62.5 % of the tile.
  let widest = natural("NEW")
  let lineHeight = 10 * stretchY
  let tall = CGFloat(lines.count) * lineHeight + gap * CGFloat(lines.count - 1)
  let unit = size * 0.625 / widest
  let left = (size - widest * unit) / 2, top = (size - tall * unit) / 2
  let ink = CGColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1)

  cg.setFillColor(ink)
  for (row, line) in lines.enumerated() {
    let stretchX = widest / natural(line)
    for (column, character) in line.enumerated() {
      var place = CGAffineTransform(scaleX: unit, y: unit)
        .concatenating(CGAffineTransform(
          translationX: left + CGFloat(column) * (10 + gap) * stretchX * unit,
          y: top + CGFloat(row) * (lineHeight + gap) * unit))
      cg.addPath(glyph(character, stretchX: stretchX).copy(using: &place)!)
      cg.fillPath()
    }
  }

  let image = cg.makeImage()!
  let rep = NSBitmapImageRep(cgImage: image)
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

render(size: 1024, to: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png")
