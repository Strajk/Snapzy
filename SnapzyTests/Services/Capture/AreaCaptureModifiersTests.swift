import AppKit
@testable import Snapzy
import XCTest

final class AreaCaptureModifiersTests: XCTestCase {
  func testInheritedOptionRequiresReleaseAndCanToggleWithoutPointerMovement() {
    var modifiers = AreaCaptureModifiers(launchFlags: [.control, .option])
    let start = CGPoint(x: 100, y: 80)
    let end = CGPoint(x: 65, y: 90)
    modifiers.update(.option)
    let ordinary = CGRect(x: 65, y: 80, width: 35, height: 10)
    XCTAssertEqual(modifiers.rect(from: start, to: end), ordinary)
    modifiers.update([])
    modifiers.update(.option)
    XCTAssertEqual(modifiers.rect(from: start, to: end), CGRect(x: 65, y: 70, width: 70, height: 20))
    modifiers.update([.option, .shift])
    XCTAssertEqual(modifiers.rect(from: start, to: end), CGRect(x: 65, y: 45, width: 70, height: 70))
    modifiers.update([])
    XCTAssertEqual(modifiers.rect(from: start, to: end), ordinary)
  }

  func testSpaceMovesCenterWithoutChangingSize() {
    var modifiers = AreaCaptureModifiers(launchFlags: [])
    modifiers.update(.option)
    let start = CGPoint(x: -100, y: 80)
    let end = CGPoint(x: -65, y: 90)
    let moved = AreaSelectionMoveLogic.movedSelection(
      pointer: CGPoint(x: -40, y: 60), anchors: AreaSelectionMoveAnchors(originStart: start, anchor: end)
    )
    XCTAssertEqual(modifiers.rect(from: moved.start, to: moved.current),
                   modifiers.rect(from: start, to: end).offsetBy(dx: 25, dy: -30))
  }
}
