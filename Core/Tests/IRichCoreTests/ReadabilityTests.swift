import XCTest
@testable import IRichCore

final class ReadabilityTests: XCTestCase {
    /// iOS draws secondary text half see-through, so it is the hardest to read on a picture.
    private func secondary(on back: Double, isDark: Bool) -> [Double] {
        let ink = isDark ? [0.922, 0.922, 0.961] : [0.235, 0.235, 0.263]
        return ink.map { $0 * 0.6 + back * 0.4 }
    }

    func testTextStaysReadableOnAnyPicture() {
        for step in 0...20 {
            let shade = Double(step) / 20
            let dark = shade * (1 - Readability.veil(low: shade, high: shade, isDark: true))
            let alpha = Readability.veil(low: shade, high: shade, isDark: false), light = shade + (1 - shade) * alpha
            XCTAssertLessThanOrEqual(dark, Readability.brightest + 0.001)
            XCTAssertGreaterThanOrEqual(light, Readability.darkest - 0.001)
            XCTAssertGreaterThan(Readability.contrast(secondary(on: dark, isDark: true), [dark, dark, dark]), 3)
            XCTAssertGreaterThan(Readability.contrast(secondary(on: light, isDark: false), [light, light, light]), 2.8)
        }
    }

    func testAPictureThatIsAlreadyCalmIsLeftAlone() {
        XCTAssertEqual(Readability.veil(low: 0, high: 0.2, isDark: true), 0)
        XCTAssertEqual(Readability.veil(low: 0.9, high: 1, isDark: false), 0)
    }

    func testYourOwnColourStaysReadableUnderWhite() throws {
        for hex in ["#FFFFFF", "#FFEE00", "#00FFAA", "#123456"] {
            let mine = try XCTUnwrap(Readability.parts(hex: hex))
            XCTAssertGreaterThanOrEqual(Readability.contrast(Readability.behindWhite(mine), [1, 1, 1]), 3)
        }
        XCTAssertEqual(Readability.hex(Readability.behindWhite(try XCTUnwrap(Readability.parts(hex: "#123456")))), "#123456")
        XCTAssertNil(Readability.parts(hex: "purple"))
        XCTAssertNil(Readability.parts(hex: "#12345"))
    }
}
