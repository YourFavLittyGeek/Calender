import XCTest
import Domain
@testable import Calender

final class ContrastTests: XCTestCase {
    func testTheFormulaGivesKnownValues() {
        XCTAssertEqual(RGB(0x000000).contrast(with: RGB(0xFFFFFF)), 21, accuracy: 0.001)
        XCTAssertEqual(RGB(0x777777).contrast(with: RGB(0xFFFFFF)), 4.48, accuracy: 0.01)
    }

    /// 4.5 to 1 is what text needs.
    func testEveryColorIsReadableInBothThemes() {
        let stored = ["#FFFFFF", "#000000", "#FFFF00", "#0000FF", "#808080", "not a color"]
        let tones = Tone.accents + (Domain.Category.defaultCategories.map(\.colorHex) + stored).map(Tone.init(stored:))
        for tone in tones {
            for surface in [Tone.page, .card] {
                XCTAssertGreaterThanOrEqual(tone.light.contrast(with: surface.light), 4.5, "\(tone)")
                XCTAssertGreaterThanOrEqual(tone.dark.contrast(with: surface.dark), 4.5, "\(tone)")
            }
        }
    }

    func testAReadableColorStaysAsItIs() {
        XCTAssertEqual(Tone(stored: "#1D4ED8").light, RGB(0x1D4ED8))
        XCTAssertEqual(Tone(stored: "#10B981"), .sage)
    }
}
