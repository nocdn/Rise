import JavaScriptCore
import XCTest
@testable import Rise

final class SecurityKeyFirstTests: XCTestCase {
    @MainActor func testItIsKeptForASiteAndTheSubdomainsUnderIt() {
        let suite = "Rise.SecurityKeyFirst.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let team = URL(string: "https://team.example.com/login?next=1")!, below = URL(string: "https://www.team.example.com")!
        let first = SecurityKeyFirst(preferences: defaults)
        XCTAssertFalse(first.isOn(for: team))
        first.set(true, for: team)
        XCTAssertTrue(first.isOn(for: team) && first.isOn(for: below) && first.isOn(for: URL(string: "https://in.team.example.com")))
        XCTAssertFalse(first.isOn(for: URL(string: "https://example.com")) || first.isOn(for: URL(string: "https://otherteam.example.com")) || first.isOn(for: URL(string: "rise://debug")) || first.isOn(for: nil))
        XCTAssertTrue(SecurityKeyFirst(preferences: defaults).isOn(for: team), "It's still on at the next launch")

        // A private window's own choice goes with it.
        let hidden = SecurityKeyFirst(preferences: defaults, remembers: false), other = URL(string: "https://other.example")!
        XCTAssertTrue(hidden.isOn(for: team))
        hidden.set(true, for: other); hidden.set(false, for: team)
        XCTAssertTrue(hidden.isOn(for: other) && !hidden.isOn(for: team))
        XCTAssertEqual(SecurityKeyFirst(preferences: defaults).sites, ["team.example.com"])

        // Off from a page under it is off for all of it.
        first.set(false, for: below)
        XCTAssertTrue(first.sites.isEmpty && SecurityKeyFirst(preferences: defaults).sites.isEmpty)
    }

    /// The page's functions, with an extension's script coming after Rise's as it does in the engine.
    /// Returns what the browser was asked for, and what the extension took.
    @MainActor private func ask(_ call: String, host: String = "team.example.com", above: [String] = [], sites: Set<String> = ["example.com"]) throws -> (browser: String, extension: String) {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "") }
        context.evaluateScript("""
            const asked = [], took = [];
            class URL { constructor(text) { const at = /^https?:\\/\\/([^\\/:]+)/.exec(text); if (!at) throw new TypeError(); this.hostname = at[1]; } }
            const location = {hostname: '\(host)', ancestorOrigins: \(String(decoding: try JSONEncoder().encode(above), as: UTF8.self))};
            class CredentialsContainer {
              get(options) { if (!(this instanceof CredentialsContainer)) throw new TypeError(); asked.push(['get', options]); }
              create(options) { if (!(this instanceof CredentialsContainer)) throw new TypeError(); asked.push(['create', options]); }
            }
            const navigator = {credentials: new CredentialsContainer()};
            """)
        context.evaluateScript(SecurityKeyFirst.script(sites))
        context.evaluateScript("""
            for (const name of ['get', 'create']) {
              try { Object.defineProperty(navigator.credentials, name, {configurable: false, enumerable: true, get: () => options => { took.push(name); }, set() {}}); } catch {}
            }
            (() => { 'use strict'; navigator.credentials.get = null; })();
            \(call);
            """)
        return (context.evaluateScript("JSON.stringify(asked)").toString(), context.evaluateScript("took.join()").toString())
    }

    @MainActor func testTheBrowserIsAskedForAKeyBeforeAnExtension() throws {
        var answer = try ask("navigator.credentials.get({publicKey: {rpId: 'example.com', hints: ['client-device']}, mediation: 'optional'})")
        XCTAssertEqual(answer.browser, #"[["get",{"publicKey":{"rpId":"example.com","hints":["security-key"]},"mediation":"optional"}]]"#)
        XCTAssertEqual(answer.extension, "")
        answer = try ask("navigator.credentials.create({publicKey: {rp: {}}})")
        XCTAssertEqual(answer.browser, #"[["create",{"publicKey":{"rp":{},"hints":["security-key"]}}]]"#)
        // One that's to stay on this Mac, or isn't a passkey, is asked for as it was.
        answer = try ask("navigator.credentials.create({publicKey: {authenticatorSelection: {authenticatorAttachment: 'platform'}}})")
        XCTAssertEqual(answer.browser, #"[["create",{"publicKey":{"authenticatorSelection":{"authenticatorAttachment":"platform"}}}]]"#)
        answer = try ask("navigator.credentials.get({password: true}); navigator.credentials.get()")
        XCTAssertEqual(answer.browser, #"[["get",{"password":true}],["get",null]]"#)
    }

    @MainActor func testOnlyOnThePagesOfItsSites() throws {
        let call = "navigator.credentials.get({publicKey: {}})", key = #"[["get",{"publicKey":{"hints":["security-key"]}}]]"#
        XCTAssertEqual(try ask(call, host: "example.com").browser, key)
        XCTAssertEqual(try ask(call, host: "notexample.com").extension, "get", "Left to the extension")
        // A frame goes by the page it's in, whoever's it is.
        XCTAssertEqual(try ask(call, host: "signin.other", above: ["https://middle.other", "https://team.example.com:8443"]).browser, key)
        XCTAssertEqual(try ask(call, host: "example.com", above: ["https://other.example"]).extension, "get")
        XCTAssertEqual(try ask(call, host: "example.com", above: ["null"]).extension, "get")
    }
}
