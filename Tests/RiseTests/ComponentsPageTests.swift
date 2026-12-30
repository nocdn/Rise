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
                    print(StyleSet.isOn ? "SET" : "OWN", theme.isDark ? "DARK " : "LIGHT", specimen.component.name, "|", specimen.subjectSizes.map { "\(Int($0.width))×\(Int($0.height))" }.joined(separator: " "), "|",
                          specimen.specification.map { "\($0.key): \($0.value)" }.joined(separator: "; "))
                }
            }
        }
    }

    func testTheStyleSetDrawsEveryComponentFromItsFewValuesAndBackAgain() throws {
        let (browser, end) = makeBrowser(); defer { end() }
        browser.showComponents()
        let gallery = try XCTUnwrap(browser.selectedTab?.page as? ComponentsPage).gallery
        func values() -> [String: Set<GalleryValue>] { gallery.specimens.reduce(into: [:]) { $0[$1.component.name] = $1.values } }
        // Until everything's been drawn and reads the same twice, however busy the Mac is.
        func settle() {
            var last: [String: Set<GalleryValue>] = [:]
            for _ in 0..<12 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
                gallery.displayIfNeeded(); gallery.measure()
                let now = values()
                if now == last { return }
                last = now
            }
        }
        settle()
        let before = values()
        defer { StyleSet.turn(false) }
        StyleSet.turn(true)
        for theme in [RiseTheme.neutral, .dark] {
            gallery.appTheme = theme; settle()
            var corners = Set<ComponentLook.Corner>(), shadows = Set<[ComponentLook.Shadow]>(), borders = Set<ComponentLook.Edge>()
            for specimen in gallery.specimens {
                for value in specimen.values {
                    switch value {
                    case .corner(let corner): corners.insert(corner)
                    case .shadow(let shadow): shadows.insert(shadow)
                    case .edge(let edge) where edge.ink.isNeutral: borders.insert(edge)
                    default: break
                    }
                }
                if ProcessInfo.processInfo.environment["RISE_COMPONENTS_LIST"] != nil {
                    print("SET", theme.isDark ? "DARK " : "LIGHT", specimen.component.name, "|", specimen.specification.map { "\($0.key): \($0.value)" }.joined(separator: "; "))
                }
            }
            // A tab in a group is 2 pt inside its card, too close for the step below, and a
            // permission's picture is 6 pt inside its own, halfway between two.
            XCTAssertEqual(corners, [.radius(4), .radius(6), .radius(8), .radius(10), .radius(12), .radius(16), .full])
            // The tab switcher is Light in both themes, so Dark has its shadow and border as well.
            let drawnIn = theme.isDark ? [true, false] : [false]
            let allowed = Set(drawnIn.flatMap { dark in [Lift.resting, .raised, .floating].map { lift -> String in
                let shadow = lift.shadow(dark: dark)
                return "Black \(Int((shadow.opacity*100).rounded()))%, blur \(Int(shadow.blur)), y \(Int(shadow.y))"
            } })
            for shadow in shadows { XCTAssertTrue(shadow.count == 1 && allowed.contains(shadow[0].text), "\(shadow.map(\.text))") }
            let edges = Set(drawnIn.flatMap { dark in [Hairline.quiet, .strong].compactMap { ComponentLook.Ink($0.color(dark: dark).cgColor) }.map { ComponentLook.Edge(width: 0.5, ink: $0) } })
            XCTAssertTrue(borders.isSubset(of: edges), "\(borders.map(\.text))")
        }
        gallery.appTheme = .neutral; settle()
        StyleSet.turn(false); settle()
        for (name, values) in values() { XCTAssertEqual(values, before[name], "\(name) has its own look again") }
    }
}
