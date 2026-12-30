#if !SWIFT_PACKAGE
import XCTest
import SwiftUI
@testable import Asakai

final class ReadingSizeIconTests: XCTestCase {
    @MainActor
    func testDividerFlipsOnTheSplitAxisInBothOrientations() throws {
        for side in [true, false] {
            for expanded in [false, true] {
                let icon = ReadingSizeIcon(sideBySide: side, expanded: expanded)
                    .frame(width: 44, height: 44).background(Color.white)
                    .environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: icon)
                renderer.scale = 4
                let image = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(image.width, 176)
                XCTAssertEqual(image.height, 176)
                // Count ink across both possible divider positions. A short arrow
                // should never span the full width of the inner panel.
                func ink(_ offset: CGFloat) throws -> Int {
                    let centre = 88 + Int((4 * offset).rounded())
                    let rect = side ? CGRect(x: centre - 1, y: 72, width: 3, height: 32)
                                    : CGRect(x: 72, y: centre - 1, width: 32, height: 3)
                    let strip = try XCTUnwrap(image.cropping(to: rect))
                    let context = try XCTUnwrap(CGContext(data: nil, width: strip.width, height: strip.height,
                        bitsPerComponent: 8, bytesPerRow: strip.width, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue))
                    context.draw(strip, in: CGRect(origin: .zero, size: rect.size))
                    let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                    return (0..<96).filter { bytes[$0] < 175 }.count
                }
                let divider: CGFloat = expanded ? 2.7 : -2.7
                XCTAssertGreaterThan(try ink(divider), 75)
                XCTAssertLessThan(try ink(-divider), 70)
            }
        }
    }
}
#endif
