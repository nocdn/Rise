import AppKit
import XCTest
import RiseCore
@testable import Rise

@MainActor final class ComponentsPageTests: XCTestCase {
    private func makeBrowser() -> (BrowserController, () -> Void) {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false)
        return (browser, { browser.saveWork?.cancel(); browser.suggestionFavicons.cancel(); browser.window?.close(); try? FileManager.default.removeItem(at: folder) })
    }

    func testComponentsOpenAsAPageRiseDrawsItself() throws {
        let (browser, end) = makeBrowser(); defer { end() }
        browser.showComponents()
        let tab = try XCTUnwrap(browser.selectedTab)
        XCTAssertTrue(tab.page is ComponentsPage)
        XCTAssertEqual(tab.url, RisePages.components)
        let count = browser.tabs.count
        browser.showComponents()
        XCTAssertEqual(browser.tabs.count, count, "The tab already showing them is selected")
        tab.load(URL(string: "about:blank")!)
        XCTAssertFalse(tab.page is ComponentsPage, "Anywhere else needs the engine's page")
    }

    func testEveryComponentIsMadeInBothThemesAndMeasured() throws {
        let (browser, end) = makeBrowser(); defer { end() }
        browser.showComponents()
        let gallery = try XCTUnwrap(browser.selectedTab?.page as? ComponentsPage).gallery
        for theme in [RiseTheme.neutral, .dark] {
            gallery.appTheme = theme
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
            let specimens = gallery.specimens
            XCTAssertEqual(specimens.count, ComponentCatalog.sections.flatMap(\.components).count)
            for specimen in specimens {
                XCTAssertFalse(specimen.subjectSizes.isEmpty, "\(specimen.component.name) has nothing to show")
                for size in specimen.subjectSizes {
                    XCTAssertGreaterThan(min(size.width, size.height), 4, "\(specimen.component.name) is \(size)")
                }
                if ProcessInfo.processInfo.environment["RISE_COMPONENTS_LIST"] != nil {
                    print(theme.isDark ? "DARK " : "LIGHT", specimen.component.name, "|", specimen.subjectSizes.map { "\(Int($0.width))×\(Int($0.height))" }.joined(separator: " "), "|",
                          specimen.specification.map { "\($0.key): \($0.value)" }.joined(separator: "; "))
                }
            }
        }
    }
}
