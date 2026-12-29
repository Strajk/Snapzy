//
//  NumberedFrameMovie.swift
//  SnapzyTests
//
//  Synthetic movie whose frames carry their own number, so a test can tell neighbours apart.
//

import AVFoundation
import CoreGraphics
import XCTest

enum NumberedFrameMovie {
  static let size = CGSize(width: 640, height: 360)
  private static let bits = 8

  /// H.264 movie; frame `n` shows `n` as a row of black/white bars over a moving color field.
  static func make(in directory: URL, name: String = "numbered.mov", frames: Int = 90, fps: Int32 = 30) async throws -> URL {
    let url = directory.appendingPathComponent(name)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: Int(size.width),
      kCVPixelBufferHeightKey as String: Int(size.height),
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
    for index in 0 ..< frames {
      while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
      var buffer: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
      let frame = try XCTUnwrap(buffer)
      draw(index, of: frames, into: frame)
      adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    return url
  }

  /// The number in an unzoomed, unpadded frame of any size.
  static func number(in image: CGImage) -> Int {
    let pixels = Pixels(image, width: Int(size.width), height: Int(size.height))
    let bar = Int(size.width) / bits
    return (0 ..< bits).reduce(0) { value, bit in
      value | (pixels.luma(x: bit * bar + bar / 2, y: 40) > 128 ? 1 << bit : 0)
    }
  }

  static func number(in buffer: CVPixelBuffer) throws -> Int {
    let context = CIContext(options: nil)
    let image = CIImage(cvPixelBuffer: buffer)
    return number(in: try XCTUnwrap(context.createCGImage(image, from: image.extent)))
  }

  /// Mean absolute channel difference (0…255) after drawing both in sRGB.
  static func difference(_ a: CGImage, _ b: CGImage) -> Double {
    let first = Pixels(a, width: a.width, height: a.height)
    let second = Pixels(b, width: a.width, height: a.height)
    let total = zip(first.bytes, second.bytes).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return Double(total) / Double(first.bytes.count) * 4 / 3
  }

  private static func draw(_ index: Int, of frames: Int, into buffer: CVPixelBuffer) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let context = CGContext(
      data: CVPixelBufferGetBaseAddress(buffer),
      width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
      space: CGColorSpace(name: CGColorSpace.itur_709)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else { return }
    let progress = CGFloat(index) / CGFloat(frames)
    context.setFillColor(CGColor(srgbRed: 0.15, green: 0.35, blue: 0.75, alpha: 1))
    context.fill(CGRect(origin: .zero, size: size))
    context.setFillColor(CGColor(srgbRed: 0.95, green: 0.55, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: progress * size.width * 0.8, y: 60, width: size.width * 0.2, height: 160))
    let bar = size.width / CGFloat(bits)
    for bit in 0 ..< bits {
      context.setFillColor(gray: index >> bit & 1 == 1 ? 1 : 0, alpha: 1)
      context.fill(CGRect(x: CGFloat(bit) * bar, y: size.height - 80, width: bar, height: 80))
    }
  }

  private struct Pixels {
    let width: Int
    var bytes: [UInt8]

    init(_ image: CGImage, width: Int, height: Int) {
      self.width = width
      bytes = [UInt8](repeating: 0, count: width * height * 4)
      let context = CGContext(
        data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
      context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func luma(x: Int, y: Int) -> Int {
      let offset = (y * width + x) * 4
      return (Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2])) / 3
    }
  }
}
