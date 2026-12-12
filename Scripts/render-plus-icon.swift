// Renders newnew+'s icon: swift Scripts/render-plus-icon.swift <output.png>
// Then copy it to Plus/Assets.xcassets/PlusIcon.appiconset/icon-1024.png.
//
// newnew's own icon in negative: NEW over NEW, black on white, every pixel of
// Newnew/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png inverted. The name under it
// on the home screen says "newnew plus". Opaque, no alpha: the App Store refuses icons with one.

import AppKit

let source = URL(fileURLWithPath: "Newnew/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
guard let image = NSImage(contentsOf: source)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
  fatalError("Run from the repository's root: the app icon wasn't found.")
}
let size = image.width
let cg = CGContext(
  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
cg.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
let pixels = cg.data!.bindMemory(to: UInt8.self, capacity: cg.bytesPerRow * size)
for y in 0..<size {
  for x in 0..<size {
    let i = y * cg.bytesPerRow + x * 4
    for c in 0..<3 { pixels[i + c] = 255 - pixels[i + c] }
  }
}
let output = NSBitmapImageRep(cgImage: cg.makeImage()!)
try! output.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
