//
//  CompareTestImages.swift
//  SnapzyTests
//

import AppKit
import ImageIO
@testable import Snapzy
import UniformTypeIdentifiers
import XCTest

enum CompareTestImages {
  typealias Paint = (CGContext) -> Void

  /// Fills in y-down pixel coordinates.
  static func make(
    _ width: Int, _ height: Int,
    space: CFString = CGColorSpace.sRGB,
    background: CGColor? = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
    paint: Paint = { _ in }
  ) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    if let background {
      context.setFillColor(background)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    paint(context)
    return try XCTUnwrap(context.makeImage())
  }

  static func pair(_ older: CGImage, _ newer: CGImage) throws -> ComparePair {
    let space = CompareImageLoader.workingColorSpace(older.colorSpace, newer.colorSpace)
    return try ComparePair(
      older: CompareImage(cgImage: older, pixelScale: nil, colorSpace: space),
      newer: CompareImage(cgImage: newer, pixelScale: nil, colorSpace: space)
    )
  }

  static func write(
    _ image: CGImage,
    to url: URL,
    dpi: Double? = nil,
    type: UTType = .png,
    quality: Double = 0.9
  ) throws {
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
    )
    var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
    if let dpi {
      properties[kCGImagePropertyDPIWidth] = dpi
      properties[kCGImagePropertyDPIHeight] = dpi
    }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
  }

  /// RGBA of one pixel, top-left origin, converted to sRGB.
  static func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
    let cropped = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    var bytes = [UInt8](repeating: 0, count: 4)
    let context = try XCTUnwrap(CGContext(
      data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return bytes.map(Int.init)
  }
}
