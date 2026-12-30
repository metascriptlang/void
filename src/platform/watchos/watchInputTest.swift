import XCTest

final class WatchInputTest: XCTestCase {
	@MainActor
	func testTouchAndCrownReachTheProgram() {
		let app = XCUIApplication(bundleIdentifier: "dev.void.watch")
		app.launch()
		keepScreen("start")

		app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
		keepScreen("tap")

		let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
		from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)))
		keepScreen("drag")

		XCUIDevice.shared.rotateDigitalCrown(delta: -0.25)
		keepScreen("crown")
	}

	@MainActor
	private func keepScreen(_ name: String) {
		sleep(1)
		let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
		screen.name = name
		screen.lifetime = .keepAlways
		add(screen)
	}
}
