import AppKit

@MainActor extension BrowserController {
    /// The page bar follows the selected page, or each of a split's its own (`SplitNavBar.swift`),
    /// and an open Peek's bar its page (`PeekBar.swift`): its address and title, its zoom, its load
    /// and its colour.
    func updatePlainBar() {
        let tabBars = pageBarTabs
        let before = [plainBarTabID, splitBarTabID, peekBarTabID]
        showPageBar(navBar, tab: tabBars.first?.tab, shown: &plainBarTabID)
        if tabBars.count == 2 { showPageBar(splitBar, tab: tabBars[1].tab, shown: &splitBarTabID) } else if splitBar.superview === pageClip { splitBarTabID = nil }
        updatePeekBar()
        let bars = allPageBarTabs
        if before != [plainBarTabID, splitBarTabID, peekBarTabID] {
            if plainBarColors.count > tabs.count+8 {
                let ids = Set(tabs.map(\.id) + [peekTab?.id].compactMap { $0 }); plainBarColors = plainBarColors.filter { ids.contains($0.key) }
            }
            samplePlainBarColor()
        }
        // A page's top changes as it loads, navigates and takes the theme; the bar keeps up then.
        let pages = bars.map { "\($0.tab.id) \($0.tab.url?.absoluteString ?? "") \($0.tab.title) \($0.tab.isLoading)" }.joined(separator: "\n") + theme.rawValue
        if pages != plainBarPages || bars.contains(where: { $0.tab.isLoading }) { plainBarPages = pages; watchPlainBarColor() }
        // And as it's scrolled, typed in or clicked.
        if plainBarMonitor == nil {
            plainBarMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseUp, .magnify]) { [weak self] event in
                if let self, event.window === self.window { self.watchPlainBarColor(for: 1) }
                return event
            }
        }
    }

    /// Looks at the bar's colour 3.5 times a second while the page may be changing, and stops once
    /// it has been still for `seconds`: copying the page's top each time costs the GPU, so a page
    /// that isn't changing isn't looked at.
    func watchPlainBarColor(for seconds: TimeInterval = 1.5) {
        plainBarWatchedUntil = max(plainBarWatchedUntil, Date(timeIntervalSinceNow: seconds))
        guard plainBarTimer == nil else { return }
        samplePlainBarColor()
        let timer = Timer(timeInterval: 1/3.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.samplePlainBarColor()
                // The last look is after it has settled.
                if Date() > self.plainBarWatchedUntil, !self.allPageBarTabs.contains(where: { $0.tab.isLoading }) {
                    timer.invalidate(); self.plainBarTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common); plainBarTimer = timer
    }

    func samplePlainBarColor() {
        guard !plainBarSampling, window?.occlusionState.contains(.visible) == true else { return }
        // A window with no tab yet, as a new private window opens, has the theme's page colour.
        if plainBarTabID == nil { navBar.setColor(theme.page, animated: false) }
        var pages: [(bar: PlainNavBar, tab: BrowserTab)] = []
        for (bar, tab) in allPageBarTabs {
            if tab.url != nil, tab.page is ChromiumPage { pages.append((bar, tab)) }
            else { bar.setColor(((tab.page as? ComponentsPage)?.gallery.theme ?? theme).page, animated: true) }
        }
        guard !pages.isEmpty else { return }
        plainBarSampling = true
        Task { [weak self] in
            for (bar, tab) in pages {
                let color = await (tab.page as? ChromiumPage)?.topColor()
                guard let self else { return }
                // Nothing drawn to look at, as a hidden page: the bar keeps the colour it has.
                guard let color else { continue }
                self.plainBarColors[tab.id] = color
                let shown = bar === self.navBar ? self.plainBarTabID : bar === self.splitBar ? self.splitBarTabID : self.peekBarTabID
                if shown == tab.id { bar.setColor(color, animated: true) }
            }
            self?.plainBarSampling = false
        }
    }
}

/// The colour along a page's top edge, from what the page really draws there rather than its CSS,
/// which a canvas, a see-through tint or a picture can hide: the most common one in a strip of it.
enum PageTopColor {
    /// The strip looked at, in points from the page's top, and the pixels it's shrunk to as it's
    /// copied: enough to tell a background from the text and icons on it.
    static let strip = (top: 1.0, height: 2.0), pixels = (width: 240.0, height: 2.0)

    /// The most common colour in `image`, near shades counted together and averaged, in sRGB.
    static func dominant(in image: CGImage) -> NSColor? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width*height*4)
        var groups: [Int: (count: Int, red: Int, green: Int, blue: Int)] = [:]
        for index in stride(from: 0, to: width*height*4, by: 4) where bytes[index+3] > 250 {
            let red = Int(bytes[index]), green = Int(bytes[index+1]), blue = Int(bytes[index+2])
            let key = (red >> 2) << 12 | (green >> 2) << 6 | blue >> 2
            let group = groups[key] ?? (0, 0, 0, 0)
            groups[key] = (group.count+1, group.red+red, group.green+green, group.blue+blue)
        }
        guard let best = groups.values.max(by: { $0.count < $1.count }) else { return nil }
        let count = CGFloat(best.count)
        return NSColor(srgbRed: CGFloat(best.red)/count/255, green: CGFloat(best.green)/count/255, blue: CGFloat(best.blue)/count/255, alpha: 1)
    }
}
