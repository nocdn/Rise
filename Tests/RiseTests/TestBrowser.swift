import Foundation
@testable import Rise

extension BrowserController {
    /// A browser with a new folder of its own. `BrowserController()` is the everyday one: it opens the
    /// tabs of whoever runs the tests, and saves what a test does to them.
    static func forTests() -> BrowserController {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false)
    }
}
