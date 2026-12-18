import AppKit
import XCTest

@testable import KeynoteCompanion

final class MenuWindowFitTests: XCTestCase {
    func testShrinksTheWindowToAShorterMenuAndKeepsItsTopEdge() {
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 300, width: 340, height: 482), styleMask: .borderless,
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let fit = MenuWindowFit.Fit(frame: NSRect(x: 0, y: 0, width: 340, height: 482))
        window.contentView?.addSubview(fit)

        // Settings closes: the menu is shorter, and the window follows in the same step.
        fit.setFrameSize(NSSize(width: 340, height: 288))
        XCTAssertEqual(window.frame.height, 288)
        XCTAssertEqual(window.frame.maxY, 782)

        // Settings opens: growing is left to macOS, which already does it.
        fit.setFrameSize(NSSize(width: 340, height: 482))
        XCTAssertEqual(window.frame.height, 288)
    }
}
