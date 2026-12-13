import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarStripGateTests: XCTestCase {
    func testChangedStripIsShown() {
        var shown: [MenuBarContent] = []
        var gate = StatusItemController.StripGate()
        gate.show(makeContent(value: "42%"), using: { shown.append($0) })
        gate.show(makeContent(value: "43%"), using: { shown.append($0) })
        gate.show(makeContent(value: "43%"), using: { shown.append($0) })
        XCTAssertEqual(shown, [makeContent(value: "42%"), makeContent(value: "43%")])
    }

    func testChangesToAvailableWidthRefreshTheStrip() {
        var shown: [MenuBarContent] = []
        var gate = StatusItemController.StripGate()
        var narrow = makeContent(value: "42%")
        narrow.availableWidth = 40
        gate.show(makeContent(value: "42%"), using: { shown.append($0) })
        gate.show(narrow, using: { shown.append($0) })
        gate.show(narrow, using: { shown.append($0) })
        XCTAssertEqual(shown, [makeContent(value: "42%"), narrow])
    }

    /// A placement measured differently in the bar and in the overflow must not re-set the image when
    /// the columns it packs into are the same: every reset relayouts the bar and moves this item,
    /// which is the next measurement — the bounce.
    func testAvailableWidthThatKeepsTheSameColumnsDoesNotRefreshTheStrip() {
        var shown: [MenuBarContent] = []
        var gate = StatusItemController.StripGate()
        var narrower = makeContent(value: "42%")
        narrower.availableWidth = 300

        gate.show(makeContent(value: "42%"), using: { shown.append($0) })
        gate.show(narrower, using: { shown.append($0) })

        XCTAssertEqual(shown.count, 1)
    }

    func testPlacementMayGrowTheStrip() {
        var gate = StatusItemController.StripWidthGate(width: 200)
        gate.recordRendered(180)

        XCTAssertEqual(gate.accept(400, screenChanged: false), 400)
        XCTAssertEqual(gate.width, 400)
    }

    /// The overflow measures as less room than the bar has. Shrinking to what it reports is what made
    /// a strip wider than the space right of the notch bounce between the overflow and the bar.
    func testPlacementNeverShrinksBelowWhatTheStripRenders() {
        var gate = StatusItemController.StripWidthGate(width: 400)
        gate.recordRendered(340)

        XCTAssertNil(gate.accept(180, screenChanged: false))
        XCTAssertNil(gate.accept(320, screenChanged: false), "a measure between the trimmed image and the columns' width still truncates a column and loops")
        XCTAssertEqual(gate.width, 400)
        XCTAssertEqual(gate.accept(360, screenChanged: false), 360, "room down to the rendered width is still accepted")
    }

    func testScreenChangeAcceptsAnyWidth() {
        var gate = StatusItemController.StripWidthGate(width: 400)
        gate.recordRendered(340)

        XCTAssertEqual(gate.accept(120, screenChanged: true), 120)
        XCTAssertEqual(gate.width, 120)
    }

    func testUnchangedPlacementIsIgnored() {
        var gate = StatusItemController.StripWidthGate(width: 400)
        gate.recordRendered(340)

        XCTAssertNil(gate.accept(400, screenChanged: false))
        XCTAssertNil(gate.accept(400, screenChanged: true))
    }

    /// Selecting fewer readings renders a narrower strip, and the next placement may follow it down.
    func testAReasonableShrinkReturnsAfterTheStripItselfShrinks() {
        var gate = StatusItemController.StripWidthGate(width: 400)
        gate.recordRendered(340)
        gate.recordRendered(200)

        XCTAssertEqual(gate.accept(260, screenChanged: false), 260)
    }

    private func makeContent(value: String) -> MenuBarContent {
        MenuBarContent(items: [MenuBarContent.Item(
            id: "claude.session",
            provider: Provider(id: "claude", kind: .claude),
            label: "Session",
            value: value
        )])
    }
}
