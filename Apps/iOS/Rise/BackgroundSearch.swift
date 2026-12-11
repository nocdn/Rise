import Foundation

/// Only real background time counts. Control Centre, alerts and other inactive transitions
/// leave the browser alone. ContinuousClock includes sleep without following wall-clock changes.
@MainActor final class BackgroundSearch {
    static let timeout: Duration = .seconds(5 * 60)
    private static let opensNewPageKey = "OpensNewPageAutomatically"
    /// App settings' Auto-open New Page: New Page opening by itself as Rise starts and
    /// after five minutes away. On unless turned off; off, Rise comes back to the page as it was.
    static var opensNewPage: Bool {
        get { UserDefaults.standard.object(forKey: opensNewPageKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: opensNewPageKey) }
    }
    private var backgroundedAt: ContinuousClock.Instant?
    private var revision = 0

    func enteredBackground(at now: ContinuousClock.Instant = ContinuousClock().now) {
        cancel()
        backgroundedAt = now
    }

    func becameActive(at now: ContinuousClock.Instant = ContinuousClock().now,
                      reopen: @escaping @MainActor () -> Void) {
        guard let backgroundedAt else { return }
        self.backgroundedAt = nil
        guard Self.opensNewPage, backgroundedAt.duration(to: now) >= Self.timeout else { return }
        let activation = revision
        // Let links and Home Screen actions delivered with activation take priority. They
        // cancel this request whether they arrive before or after becameActive.
        DispatchQueue.main.async { [weak self] in
            guard let self, revision == activation else { return }
            reopen()
        }
    }

    func cancel() {
        backgroundedAt = nil
        revision += 1
    }
}
