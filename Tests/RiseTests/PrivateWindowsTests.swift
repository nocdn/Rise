import XCTest
import AppKit
@testable import Rise

final class PrivateWindowsTests: XCTestCase {
    func testPrivateThemeIsDarkButNotOfferedAsAChoice() {
        XCTAssertTrue(RiseTheme.privateDark.isDark)
        XCTAssertTrue(RiseTheme.privateDark.isPrivate)
        XCTAssertTrue(RiseTheme.dark.isDark)
        XCTAssertFalse(RiseTheme.dark.isPrivate)
        XCTAssertFalse(RiseTheme.neutral.isDark)
        XCTAssertEqual(RiseTheme.allCases, [.neutral, .dark])
    }
    func testPrivateBackgroundIsASubtlePurpleDark() throws {
        let color = try XCTUnwrap(RiseTheme.privateBackground.usingColorSpace(.sRGB))
        XCTAssertLessThan(color.brightnessComponent, 0.2)
        XCTAssertGreaterThan(color.blueComponent, color.greenComponent)
        XCTAssertGreaterThan(color.redComponent, color.greenComponent)
        XCTAssertLessThan(color.saturationComponent, 0.5)
    }
    @MainActor func testPrivateSitePermissionsAreKeptOnlyInMemory() {
        let suite = "Rise.PrivatePermissionTests.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let origin = "https://example.com:443"
        SitePermissions(preferences: defaults).set(.allow, for: .microphone, origin: origin)
        let volatile = SitePermissions(preferences: defaults, remembers: false)
        // What the main window decided holds in a private one.
        XCTAssertEqual(volatile.permission(.microphone, origin: origin), .allow)
        volatile.set(.allow, for: .camera, origin: origin)
        volatile.setAutomaticPictureInPicture(false, origin: origin)
        XCTAssertEqual(volatile.permission(.camera, origin: origin), .allow)
        XCTAssertFalse(volatile.automaticPictureInPicture(origin: origin))
        let saved = SitePermissions(preferences: defaults)
        XCTAssertEqual(saved.permission(.camera, origin: origin), .ask)
        XCTAssertTrue(saved.automaticPictureInPicture(origin: origin))
        volatile.reset(origin: origin)
        XCTAssertEqual(SitePermissions(preferences: defaults).permission(.microphone, origin: origin), .allow)
    }
    @MainActor func testWindowFoldersAreRemovedAndNothingOutsideThem() throws {
        let folder = PrivateWindows.makeFolder()
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL, PrivateWindows.root.standardizedFileURL)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("session.json"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("RisePrivateOutside-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        PrivateWindows.discard(outside)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        PrivateWindows.discard(folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
