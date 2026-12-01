import XCTest
import AppKit
@testable import Shtorka

@MainActor final class EditorTests: XCTestCase {
    func testRedactionChangesOnlySelectedPixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let image = try XCTUnwrap(context.makeImage())
        let editor = Editor()
        editor.image = NSImage(cgImage: image, size: NSSize(width: 20, height: 20))
        editor.add(Mask(rect: CGRect(x: 2, y: 3, width: 5, height: 6)))
        let output = try XCTUnwrap(editor.renderedImage())
        let bitmap = try XCTUnwrap(NSBitmapImageRep(cgImage: output).colorAt(x: 3, y: 4)?.usingColorSpace(.deviceRGB))
        let outside = try XCTUnwrap(NSBitmapImageRep(cgImage: output).colorAt(x: 15, y: 15)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(bitmap.redComponent, 0.01)
        XCTAssertGreaterThan(outside.redComponent, 0.99)
        editor.undo()
        XCTAssertTrue(editor.masks.isEmpty)
    }

    func testGroupUndoRestoresSuggestions() {
        let editor = Editor()
        let suggestion = Suggestion(rect: CGRect(x: 0, y: 0, width: 10, height: 10), key: "a@example.com", kind: "Клиент")
        editor.suggestions = [suggestion]
        editor.apply(suggestion, labeled: true)
        XCTAssertEqual(editor.masks.count, 1)
        XCTAssertTrue(editor.suggestions.isEmpty)
        editor.undo()
        XCTAssertTrue(editor.masks.isEmpty)
        XCTAssertEqual(editor.suggestions.count, 1)
    }
}
