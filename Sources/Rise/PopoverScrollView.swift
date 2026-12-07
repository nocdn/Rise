import AppKit

/// Shortens only the scroll indicator's track, leaving the document viewport
/// and its full scrolling range unchanged inside a rounded popover or card.
class PopoverScrollView: NSScrollView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollerInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension NSScrollView {
    /// The hover cards' scroller (`GmailScroller`), which the calendar and Gmail cards, the AI
    /// chat and the downloads list share: a thin, light bar with no track, darker under the
    /// pointer, fading as an overlay, over a list with no background of its own.
    func useCardScroller() {
        drawsBackground = false; hasVerticalScroller = true; hasHorizontalScroller = false
        verticalScroller = GmailScroller(); verticalScroller?.controlSize = .small
        scrollerStyle = .overlay; autohidesScrollers = true
    }
}
