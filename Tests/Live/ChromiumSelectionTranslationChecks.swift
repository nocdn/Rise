// Translate on Page: the selection's text, rewritten where it stands, on a Chromium page. Only the
// selected part of a text node at either end changes, links and emphasis stay, and fields, scripts
// and text without letters are left alone. A stand-in translator is used, then Apple's own, if its
// Chinese is installed (otherwise that part is skipped, rather than asking to download it).
// python3 scripts/test-chromium-live.py Tests/Live/ChromiumSelectionTranslationChecks.swift
import AppKit
@testable import Rise
import RiseChromium
import RiseCore
import Translation

@main @MainActor struct SelectionTranslationMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+90) { print("FAIL timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.appendingPathComponent("chromium").path, keychain: false) else { exit(1) }
        let run = SelectionTranslationRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class SelectionTranslationRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var browser: BrowserController!
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ valid: Bool, _ text: String) { print(valid ? "PASS" : "FAIL", text); if !valid { failures += 1 } }
    func waitUntil(_ seconds: Double, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await condition() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return await condition()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await run() } catch { check(false, error.localizedDescription) }
            browser?.tabs.forEach { $0.cancelLoad() }; browser?.window?.orderOut(nil)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }

    func run() async throws {
        check(SelectionTranslation.offers("我先抄你的，你再抄我的"), "Chinese is offered for translation")
        check(SelectionTranslation.offers("Bonjour tout le monde, comment allez-vous aujourd’hui ?"), "French is too")
        check(!SelectionTranslation.offers("This design is really nice, and I would like to copy it."), "English isn't")
        check(!SelectionTranslation.offers("12:30 — 45 %"), "Nor is text without letters")

        let suite = "Rise.SelectionTranslation.\(UUID())", preferences = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: preferences)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1000, height: 700)); browser.window?.center()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        try """
        <!doctype html><meta charset=utf-8><title>Translation</title>
        <p id=a>Before 我先抄你的，<b>你再抄我的</b> <a href="#x">链接文字</a> 123 after</p>
        <p id=b>不在选择里</p><input id=field value="输入框">
        """.write(to: folder.appendingPathComponent("translate.html"), atomically: true, encoding: .utf8)
        let url = URL(string: "http://localhost:\(port)/translate.html")!
        let tab = browser.addTab(url: url)
        _ = await waitUntil(15) { tab.page.url?.path == url.path && !tab.page.isLoading }
        guard let page = tab.page as? ChromiumPage else { check(false, "The tab's page is Chromium's"); return }
        func evaluate(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
            try await withCheckedThrowingContinuation { continuation in
                page.evaluate(body, arguments: arguments, in: nil, world: BrowserController.selectionTranslationWorld, userGesture: false) { continuation.resume(with: $0) }
            }
        }
        // From "Before 我" (after "Before ") to the link's text, leaving " 123 after" out.
        let select = """
        const p = document.getElementById('a'), first = p.firstChild, link = p.querySelector('a').firstChild;
        const range = document.createRange(); range.setStart(first, 7); range.setEnd(link, link.data.length);
        getSelection().removeAllRanges(); getSelection().addRange(range); return String(getSelection());
        """
        let selected = try await evaluate(select) as? String ?? ""
        check(selected.hasPrefix("我先抄你的") && selected.hasSuffix("链接文字"), "The selection is set: \(selected)")
        var asked: [String] = [], language: String?
        let count = try await SelectionTranslation.translateSelection(run: { try await evaluate($0, $1) }, translate: { texts, from in
            asked = texts; language = from
            return texts.map { "[\($0)]" }
        })
        check(asked == ["我先抄你的，", "你再抄我的", "链接文字"], "Each selected run is asked for, trimmed: \(asked)")
        check(language == "zh-Hans", "From Simplified Chinese: \(language ?? "none")")
        check(SelectionTranslation.language(of: "這個設計真的很漂亮，我想學習一下") == "zh-Hant", "Traditional stays Traditional")
        check(count == 3, "All three are written: \(count)")
        let html = try await evaluate("return document.getElementById('a').innerHTML") as? String ?? ""
        check(html == ##"Before [我先抄你的，]<b>[你再抄我的]</b> <a href="#x">[链接文字]</a> 123 after"##, "In place, keeping the elements and what wasn't selected: \(html)")
        let rest = try await evaluate("return [document.getElementById('b').textContent, document.getElementById('field').value, String(getSelection())]") as? [String] ?? []
        check(rest == ["不在选择里", "输入框", ""], "Nothing else changes, and the selection is let go: \(rest)")

        // A page that changes a run while it's being translated keeps its own text.
        _ = try await evaluate("const b = document.getElementById('b'), r = document.createRange(); r.selectNodeContents(b); getSelection().removeAllRanges(); getSelection().addRange(r); return true")
        let raced = try await SelectionTranslation.translateSelection(run: { try await evaluate($0, $1) }, translate: { texts, _ in
            _ = try await evaluate("document.getElementById('b').firstChild.data = '页面改了'; return true")
            return texts.map { "[\($0)]" }
        })
        let changed = try await evaluate("return document.getElementById('b').textContent") as? String
        check(raced == 0 && changed == "页面改了", "A run the page changed meanwhile is left alone: \(changed ?? "nil")")

        // Nothing selected says so.
        _ = try await evaluate("getSelection().removeAllRanges(); return true")
        do {
            _ = try await SelectionTranslation.translateSelection(run: { try await evaluate($0, $1) }, translate: { $1 == nil ? $0 : $0 })
            check(false, "Nothing selected throws")
        } catch SelectionTranslation.Failure.nothingSelected { check(true, "Nothing selected says so") }

        // Apple's own translation, where Chinese to English is already on this Mac.
        guard #available(macOS 26.0, *) else { print("SKIP Apple translation needs macOS 26 here"); return }
        let status = await LanguageAvailabilityProbe.installed(from: "zh-Hans")
        guard status else { print("SKIP Chinese to English isn't installed on this Mac"); return }
        let translated = try await AppleSelectionTranslator.translate(["我先抄你的，你再抄我的"], from: "zh-Hans", in: page.view)
        check(translated.count == 1 && translated[0].range(of: "[A-Za-z]", options: .regularExpression) != nil && translated[0] != "我先抄你的，你再抄我的",
              "Apple's translation gives English: \(translated)")
    }
}

@available(macOS 26.0, *)
enum LanguageAvailabilityProbe {
    static func installed(from language: String) async -> Bool {
        await LanguageAvailability().status(from: Locale.Language(identifier: language), to: Locale.Language(identifier: "en")) == .installed
    }
}
