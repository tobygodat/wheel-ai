import SwiftUI

extension Kiln {
  /// A fired pot on a pale ground, as an app icon. `color` is a name from `Palette`.
  func icon(_ pot: Pot, color: String?) -> Data? {
    let size = 540, look = Look(glaze: Palette.pigment(color), angle: 0.7, coat: 1, fired: 1, lifted: 1)
    guard let bytes = pixels(pot, look, size: size), let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
          let clay = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: space,
                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                             provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let box = CGRect(x: 0, y: 0, width: size, height: size)
    return UIGraphicsImageRenderer(bounds: box, format: format).pngData { pen in
      let ground = CGGradient(colorsSpace: space, colors: [UIColor(white: 0.985, alpha: 1).cgColor, UIColor(red: 0.89, green: 0.885, blue: 0.875, alpha: 1).cgColor] as CFArray, locations: nil)!
      pen.cgContext.drawLinearGradient(ground, start: .zero, end: CGPoint(x: 0, y: size), options: [])
      UIImage(cgImage: clay).draw(in: box.insetBy(dx: 26, dy: 26))
    }
  }
}
