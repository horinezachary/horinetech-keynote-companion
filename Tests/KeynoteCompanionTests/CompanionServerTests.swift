import XCTest

@testable import KeynoteCompanion

final class CompanionServerTests: XCTestCase {
    /// Two copies of the app: the second finds the port taken, and takes it once the first lets go.
    func testListensOnceABusyPortIsFreed() {
        let config = CompanionServer.Config(port: UInt16.random(in: 50000...60000), allowRemote: false)

        let first = CompanionServer(appVersion: "test")
        let firstListening = expectation(description: "first copy listens")
        first.onStatus = { if $0.hasPrefix("Listening") { firstListening.fulfill() } }
        first.start(config)
        wait(for: [firstListening], timeout: 5)

        let second = CompanionServer(appVersion: "test")
        second.retryInterval = 0.2
        let refused = expectation(description: "second copy finds the port taken")
        refused.assertForOverFulfill = false  // it keeps trying, and is refused each time
        let secondListening = expectation(description: "second copy listens")
        second.onStatus = { status in
            if status.contains("unavailable") { refused.fulfill() }
            if status.hasPrefix("Listening") { secondListening.fulfill() }
        }
        second.start(config)
        wait(for: [refused], timeout: 5)

        first.stop()
        wait(for: [secondListening], timeout: 5)
        second.stop()
    }
}
