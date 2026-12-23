// Run from the repository root with swift scripts/Icon.swift
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(
  data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space,
  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func gradient(_ colors: [Int], _ start: CGPoint, _ end: CGPoint) {
  let stops = colors.map {
    CGColor(
      red: CGFloat($0 >> 16) / 255, green: CGFloat(($0 >> 8) & 255) / 255,
      blue: CGFloat($0 & 255) / 255, alpha: 1)
  }
  c.drawLinearGradient(
    CGGradient(colorsSpace: space, colors: stops as CFArray, locations: nil)!, start: start,
    end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
gradient([0x110e21, 0x3c2148, 0x945061], .zero, CGPoint(x: 910, y: 1160))
// An open book whose pages lift into a symmetric audio waveform.
for side in [-1, 1] {
  c.saveGState()
  c.translateBy(x: 512, y: 0)
  c.scaleBy(x: CGFloat(side), y: 1)
  for i in 0..<4 {
    let x = CGFloat(16 + i * 84)
    let y = CGFloat([213, 260, 293, 308][i])
    let top = CGFloat([646, 803, 714, 614][i])
    let p = CGMutablePath()
    p.addRoundedRect(
      in: CGRect(x: x, y: y, width: 65, height: top - y), cornerWidth: 32, cornerHeight: 32)
    c.saveGState()
    c.addPath(p)
    c.clip()
    gradient([0xff715d, 0xffbb78, 0xfff5cc], CGPoint(x: x, y: 210), CGPoint(x: x, y: top))
    c.restoreGState()
  }
  c.restoreGState()
}
let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset/Icon.png"))
