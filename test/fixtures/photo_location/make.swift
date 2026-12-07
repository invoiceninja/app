// Makes phone.jpg, .heic and .png with Apple's own writer:
//   swift test/fixtures/photo_location/make.swift test/fixtures/photo_location
// A second argument makes them that many pixels wide instead of 64. The place
// is the Eiffel Tower: 48.858370 N, 2.294481 E.
import Foundation
import ImageIO
import UniformTypeIdentifiers

let dir = CommandLine.arguments[1]
let side = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 64
let context = CGContext(
  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
  space: CGColorSpace(name: CGColorSpace.displayP3)!,
  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let pixels = context.data!.bindMemory(to: UInt8.self, capacity: side * side * 4)
for y in 0..<side {
  for x in 0..<side {
    let at = (y * side + x) * 4
    pixels[at] = UInt8(x * 255 / side)
    pixels[at + 1] = UInt8(y * 255 / side)
    pixels[at + 2] = UInt8((x * 7919 + y * 104_729 + x * y) % 64)
  }
}
let properties: [CFString: Any] = [
  kCGImagePropertyOrientation: 6,
  kCGImagePropertyTIFFDictionary: [
    kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 17 Pro",
    kCGImagePropertyTIFFDateTime: "2026:12:07 12:00:00", kCGImagePropertyTIFFSoftware: "27.1",
  ],
  kCGImagePropertyExifDictionary: [
    kCGImagePropertyExifDateTimeOriginal: "2026:12:07 12:00:00",
    kCGImagePropertyExifExposureTime: 0.01, kCGImagePropertyExifFNumber: 1.78,
    kCGImagePropertyExifLensModel: "back triple camera",
  ],
  kCGImagePropertyGPSDictionary: [
    kCGImagePropertyGPSLatitude: 48.858370, kCGImagePropertyGPSLatitudeRef: "N",
    kCGImagePropertyGPSLongitude: 2.294481, kCGImagePropertyGPSLongitudeRef: "E",
    kCGImagePropertyGPSAltitude: 312.5, kCGImagePropertyGPSAltitudeRef: 0,
    kCGImagePropertyGPSDateStamp: "2026:12:07", kCGImagePropertyGPSTimeStamp: "11:00:00",
    kCGImagePropertyGPSImgDirection: 271.5, kCGImagePropertyGPSImgDirectionRef: "T",
  ],
  kCGImageDestinationEmbedThumbnail: true,
]
let types: [(String, UTType)] = [
  ("phone.jpg", .jpeg), ("phone.heic", .heic), ("phone.png", .png),
]
for (name, type) in types {
  let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
  let destination = CGImageDestinationCreateWithURL(
    url as CFURL, type.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
  precondition(CGImageDestinationFinalize(destination), name)
}
