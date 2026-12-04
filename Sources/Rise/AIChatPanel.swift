import AppKit

/// One exchange: the pages it was asked about and the question, right-aligned, then the answer.
@MainActor final class AIChatTurnView: FlippedView {
    let id: UUID
    let chips: [AIChatPageChip]
    let bubble: AIChatBubble
    let answer: AIChatAnswerView
    /// While the question and its pages lift off the composer they're drawn by the panel, over
    /// it, and only their places here are kept.
    var isFlying = false
    private(set) var bubblePlace = NSRect.zero, answerPlace = NSRect.zero, chipPlaces: [NSRect] = []
    init(_ turn: AIChatTurn, thinking: Bool) {
        id = turn.id
        chips = turn.pages.map { AIChatPageChip($0, removable: false) }
        bubble = AIChatBubble(turn.parts)
        answer = AIChatAnswerView(thinking: thinking)
        super.init(frame: .zero)
        (chips as [NSView] + [bubble, answer]).forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyColors(_ colors: AIChatColors) {
        chips.forEach { $0.applyColors(colors) }; bubble.applyColors(colors); answer.applyColors(colors)
    }
    /// Lays the exchange out `width` wide and returns its height.
    @discardableResult func place(width: CGFloat, composerWidth: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        let right = width-AIChatStyle.trailing
        chipPlaces = []
        if !chips.isEmpty {
            // Right-aligned, as many to a row as fit.
            var rowRight = right
            for _ in chips {
                let size = AIChatStyle.chipSize
                if rowRight-size.width < AIChatStyle.leading && rowRight < right { y += size.height+8; rowRight = right }
                chipPlaces.append(NSRect(x: rowRight-size.width, y: y, width: size.width, height: size.height))
                rowRight -= size.width+8
            }
            y += AIChatStyle.chipSize.height+AIChatStyle.chipGap
        }
        let size = bubble.fit(maxWidth: floor(composerWidth*AIChatStyle.bubbleWidthFraction))
        bubblePlace = NSRect(x: right-size.width, y: y, width: size.width, height: size.height)
        if !isFlying {
            for (chip, place) in zip(chips, chipPlaces) { chip.frame = place }
            bubble.frame = bubblePlace
        }
        y += size.height+AIChatStyle.thoughtGap
        let answerWidth = width-AIChatStyle.leading-AIChatStyle.textTrailing
        let answerHeight = answer.height(for: answerWidth)
        answerPlace = NSRect(x: AIChatStyle.leading, y: y, width: answerWidth, height: answerHeight)
        answer.frame = answerPlace
        return y+answerHeight
    }
}

/// Draws its subviews without taking clicks from what's under them.
private final class PassthroughView: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Dia's chat panel, inside its docked card: New Chat and Close above the conversation, which
/// scrolls under a composer floating at the foot. Asking lifts the question off the composer up
/// to the top of the panel; the answer plays out under it with the find bar's token effect.
@MainActor final class AIChatView: FlippedView {
    let newChatButton = ChromeButton(symbol: "square.and.pencil", size: 16, title: "New Chat", action: {})
    let closeButton = ChromeButton(symbol: "xmark", size: 13, title: "Close Chat (⌘E)", action: {})
    private let hairline = Surface()
    let scroll = NSScrollView()
    private let stack = FlippedView()
    let composer = AIChatComposer()
    private(set) var turns: [AIChatTurn] = []
    private(set) var turnViews: [AIChatTurnView] = []
    private var colors = AIChatColors(.neutral), applied: AIChatColors?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?
    /// A question and its pages on their way up from the composer: where each starts, and the
    /// scroll they bring with them.
    private struct Flight { let turn: UUID, bubble: NSRect, chips: [NSRect], scrollFrom: CGFloat, scrollTo: CGFloat }
    private var lift = MotionSpring(1)
    private var flight: Flight?
    /// While an answer comes in and the conversation is at its end, it stays there, scrolling
    /// along as the answer grows. Scrolled up, it stays where it's put; scrolled back to the end,
    /// it follows again.
    private(set) var followsAnswer = false
    /// The conversation's own scrolls, which aren't the user's.
    private var scrollingItself = false
    /// A trackpad's scroll or the scroller's drag, which following leaves alone until it's done.
    private var liveScrolling = false
    private var lastScroll: CGFloat = 0
    /// Over the composer, so what lifts off it isn't drawn under its card.
    private let flightLayer = PassthroughView()
    private var scrollObservers: [NSObjectProtocol] = []
    private var answerTask: Task<Void, Never>?
    var isAnswering: Bool { answerTask != nil }

    /// Pages added from the + menu, and the page in front, which is attached until it's taken
    /// off or already in the conversation.
    private var addedPages: [AIChatAttachment] = []
    private var currentPage: AIChatAttachment?
    private var removedPageURL: URL?
    /// Pages mentioned with @ in the question, attached while they're mentioned.
    private var mentionedPages: [AIChatAttachment] = []
    /// The open pages to mention, over the composer while an @ is typed.
    let mentionMenu = AIChatMentionMenu()
    /// The @ being typed, in the panel.
    private(set) var mentionAnchor = NSRect.zero

    var onClose: (() -> Void)?
    /// Hands the keyboard back to the page.
    var onLeave: (() -> Void)?
    /// What the model needs from a page as the question is sent.
    var snapshot: ((AIChatAttachment) async -> PageAssistant.Page?)?
    /// The model's answer to the conversation: its words, and the steps it takes with its tools.
    var respond: (([[String: Any]]) -> AsyncThrowingStream<AIChatAgentEvent, Error>)?
    /// A step about a tab or a page was clicked: it goes there.
    var onStep: ((AIChatStep.Target) -> Void)?
    /// An email's Open in Gmail.
    var openEmail: ((AIChatEmailDraft) -> Void)?
    /// An event's Add: to Google Calendar or Calendar, from its button, saying when it's in.
    var addEvent: ((AIChatEventDraft, AIChatEventDraft.Calendar, NSView, @escaping () -> Void) -> Void)?
    /// Where the event cards remember the calendar last picked.
    var preferences = UserDefaults.standard
    /// Open pages the + menu offers, and the More menu's provider choice.
    var openPages: (() -> [AIChatAttachment])?
    var providerMenu: (() -> NSMenuItem)?
    var modelName: (() -> String)?
    var pasteboard = NSPasteboard.general

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .allowed; scroll.horizontalScrollElasticity = .none
        // The calendar card's scroller: a thin, light bar with no track, darker under the pointer.
        scroll.verticalScroller = GmailScroller(); scroll.verticalScroller?.controlSize = .small
        scroll.documentView = stack
        scroll.contentView.postsBoundsChangedNotifications = true
        // At once, rather than queued, to tell the user's scrolls from the conversation's own.
        let boundsChanged = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrolled() }
        }
        let startedScrolling = NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.liveScrolling = true }
        }
        let finishedScrolling = NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scroll, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.liveScrolling = false
                if self.followsAnswer { self.animate() }
            }
        }
        scrollObservers = [boundsChanged, startedScrolling, finishedScrolling]
        newChatButton.actionBlock = { [weak self] in self?.newChat() }
        closeButton.actionBlock = { [weak self] in self?.onClose?() }
        newChatButton.image = AIChatComposer.symbol("square.and.pencil", size: 16, weight: .regular)
        closeButton.image = AIChatComposer.symbol("xmark", size: 15, weight: .regular)
        composer.onSend = { [weak self] parts in self?.send(parts: parts) }
        composer.onMentionQuery = { [weak self] query, anchor in self?.showMentions(query, at: anchor) }
        composer.onMentionKey = { [weak self] key in self?.mentionKey(key) ?? false }
        composer.onMentionsChanged = { [weak self] pages in self?.mentionedPages = pages; self?.refreshAttachments() }
        mentionMenu.onPick = { [weak self] page in self?.composer.completeMention(with: page) }
        composer.onStop = { [weak self] in self?.stop() }
        composer.onRemove = { [weak self] page in self?.remove(page) }
        composer.onMotion = { [weak self] in self?.animate() }
        composer.onEscape = { [weak self] in
            guard let self else { return }
            if self.isAnswering { self.stop() } else { self.onLeave?() }
        }
        composer.plusButton.makeMenu = { [weak self] in self?.makeAddMenu() }
        composer.moreButton.makeMenu = { [weak self] in self?.makeMoreMenu() }
        [scroll, hairline, newChatButton, closeButton, composer, flightLayer, mentionMenu].forEach(addSubview)
        lift.configure(response: 0.28, bounce: 0)
        updateHeader()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { scrollObservers.forEach(NotificationCenter.default.removeObserver) }

    func putAway() {
        composer.cancelDictation()
        mentionMenu.hide()
    }

    func discard() {
        putAway()
        cancelAnswer()
        settle()
    }

    func applyColors(_ colors: AIChatColors) {
        guard colors != applied else { return }
        self.colors = colors; applied = colors
        hairline.fill = colors.hairline
        [newChatButton, closeButton].forEach { $0.hoverColor = colors.hover }
        updateHeader()
        composer.applyColors(colors)
        mentionMenu.applyColors(colors)
        // Its grey follows the chat's theme, whatever the system's is.
        scroll.verticalScroller?.appearance = NSAppearance(named: colors.dark ? .darkAqua : .aqua)
        turnViews.forEach { $0.applyColors(colors) }
        needsLayout = true
    }
    private func updateHeader() {
        // New Chat is pale until there's a chat to leave.
        newChatButton.contentTintColor = turns.isEmpty ? colors.headerIcon.withAlphaComponent(0.55) : colors.headerIcon
        newChatButton.isEnabled = !turns.isEmpty
        closeButton.contentTintColor = colors.headerIcon
        composer.hasConversation = !turns.isEmpty
    }
    private func updateHairline() {
        hairline.alphaValue = min(1, max(0, scroll.contentView.bounds.minY/6))
    }

    // MARK: Pages

    /// The page in front changed, or its title or address did.
    func setCurrentPage(_ page: AIChatAttachment?) {
        if page?.url != currentPage?.url { removedPageURL = nil }
        currentPage = page
        refreshAttachments()
    }
    private func refreshAttachments() {
        var pages = addedPages
        for page in mentionedPages where !pages.contains(where: { $0.isSamePage(as: page) || $0 == page }) { pages.append(page) }
        let asked = turns.flatMap(\.pages)
        if let page = currentPage, page.url != removedPageURL, !asked.contains(where: page.isSamePage), !pages.contains(where: page.isSamePage) {
            pages.append(page)
        }
        composer.setAttachments(pages)
    }
    private func remove(_ page: AIChatAttachment) {
        // The page in front stays off, even if it was added from the + menu as well.
        if let current = currentPage, page.isSamePage(as: current) { removedPageURL = page.url }
        addedPages.removeAll { $0.isSamePage(as: page) }
        // Its mentions stay as words, its title.
        composer.unmention(page)
        mentionedPages.removeAll { $0.isSamePage(as: page) || $0 == page }
        refreshAttachments(); composer.focus()
    }
    // MARK: Mentions

    /// The open pages matching what's typed after @, over the composer, or nothing.
    private func showMentions(_ query: String?, at anchor: NSRect) {
        guard let query else { mentionMenu.hide(); return }
        let pages = AIChatAttachment.mentionable(mentionCandidates, query: query)
        // Nothing matching, the @ is just a word, until something does again.
        guard !pages.isEmpty else { mentionMenu.hide(); return }
        mentionAnchor = convert(composer.mentionAt ?? anchor, from: composer)
        // As many rows as fit between the header and the @.
        let room = mentionAnchor.minY-AIChatMentionMenu.gap-AIChatStyle.headerHeight-AIChatMentionMenu.margin
        mentionMenu.rowLimit = max(1, Int((room-mentionMenu.size(rows: 0).height)/AIChatMentionMenu.rowHeight))
        mentionMenu.show(pages)
        placeMentionMenu()
    }
    /// Every open page, the one in front first.
    var mentionCandidates: [AIChatAttachment] {
        var pages = openPages?() ?? []
        if let current = currentPage {
            pages.removeAll { $0.isSamePage(as: current) || $0 == current }
            pages.insert(current, at: 0)
        }
        return pages
    }
    private func mentionKey(_ key: AIChatComposer.MentionKey) -> Bool {
        guard mentionMenu.isShown else { return false }
        switch key {
        case .up: mentionMenu.move(-1)
        case .down: mentionMenu.move(1)
        case .pick: return mentionMenu.pickSelected()
        case .dismiss: mentionMenu.hide()
        }
        return true
    }
    /// Just above the @'s line, its favicons starting where the @ is, within the composer's right edge.
    private func placeMentionMenu() {
        guard mentionMenu.isShown else { return }
        // The composer grows upwards as lines are added, taking the @ with it.
        composer.layoutSubtreeIfNeeded()
        if let at = composer.mentionAt { mentionAnchor = convert(at, from: composer) }
        let size = mentionMenu.preferredSize, margin = AIChatMentionMenu.margin
        // Its favicons start where the @ is, as far right as the composer goes.
        let left = mentionAnchor.minX-AIChatMentionMenu.padding-AIChatMentionMenu.Row.inset
        let x = max(margin, min(left, composer.frame.maxX-size.width))
        let y = max(AIChatStyle.headerHeight+margin, mentionAnchor.minY-AIChatMentionMenu.gap-size.height)
        mentionMenu.frame = NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func makeAddMenu() -> NSMenu {
        let menu = NSMenu()
        let attached = composer.attachments
        let pages = (openPages?() ?? []).filter { page in !attached.contains(where: page.isSamePage) }
        let header = NSMenuItem(title: pages.isEmpty ? "No Other Pages Open" : "Add an Open Page", action: nil, keyEquivalent: "")
        header.isEnabled = false; menu.addItem(header)
        for page in pages.prefix(20) {
            let item = Self.menuItem(page.title.isEmpty ? page.subtitle : page.title) { [weak self] in
                guard let self else { return }
                if let removed = self.removedPageURL, page.url == removed { self.removedPageURL = nil }
                self.addedPages.append(page); self.refreshAttachments(); self.composer.focus()
            }
            if let favicon = page.favicon?.copy() as? NSImage { favicon.size = NSSize(width: 16, height: 16); item.image = favicon }
            menu.addItem(item)
        }
        return menu
    }
    private static func menuItem(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.invoke), keyEquivalent: "")
        let handler = MenuAction(action); item.target = handler; item.representedObject = handler
        return item
    }
    private func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        if let name = modelName?() {
            let model = NSMenuItem(title: name, action: nil, keyEquivalent: ""); model.isEnabled = false
            menu.addItem(model)
        }
        if let provider = providerMenu?() { menu.addItem(provider) }
        menu.addItem(.separator())
        let newChat = Self.menuItem("New Chat") { [weak self] in self?.newChat() }
        newChat.isEnabled = !turns.isEmpty
        menu.addItem(newChat)
        return menu
    }

    // MARK: Conversation

    func newChat() {
        cancelAnswer(); land()
        turns = []; turnViews.forEach { $0.removeFromSuperview() }; turnViews = []
        addedPages = []; removedPageURL = nil; mentionedPages = []
        composer.clear(); composer.isAnswering = false
        refreshAttachments(); updateHeader()
        followsAnswer = false; scroll(to: 0)
        needsLayout = true; composer.focus()
    }
    func send(_ question: String) { send(parts: [.text(question)]) }
    func send(parts: [AIChatQuestionPart]) {
        guard !isAnswering else { return }
        mentionMenu.hide()
        let turn = AIChatTurn(parts: parts, pages: composer.attachments)
        let history = turns
        turns.append(turn)
        let view = AIChatTurnView(turn, thinking: true)
        view.applyColors(colors)
        configure(view, for: turn.id)
        stack.addSubview(view); turnViews.append(view)
        addedPages = []; mentionedPages = []
        land()
        let text = convert(composer.textFrame, from: composer)
        let chips = composer.chipFrames.map { convert($0, from: composer) }
        composer.clear(); composer.isAnswering = true
        refreshAttachments(); updateHeader()
        layOutConversation()
        followsAnswer = true
        liftOff(view, text: text, chips: chips)
        view.answer.beginThinking()
        ask(turn, history: history, in: view)
    }
    private func configure(_ view: AIChatTurnView, for id: UUID) {
        view.answer.onCopy = { [weak self, weak view] in
            guard let self, let view else { return }
            self.pasteboard.clearContents(); self.pasteboard.setString(view.answer.textView.string, forType: .string)
        }
        view.answer.onRegenerate = { [weak self] in self?.regenerate(id) }
        view.answer.onStep = { [weak self] target in self?.onStep?(target) }
        view.answer.preferences = preferences
        view.answer.onDraftChange = { [weak self] step, draft in self?.setDraft(draft, step: step, turn: id) }
        view.answer.onAddEvent = { [weak self] draft, calendar, button, added in self?.addEvent?(draft, calendar, button, added) }
        view.answer.onResize = { [weak self] in self?.layOutConversation() }
        view.answer.onOpenEmail = { [weak self] draft in self?.openEmail?(draft) }
    }
    /// Only the latest email in the conversation stays open, and the events of the latest answer
    /// that made any, which may be several; those before them fold up.
    func foldEarlierCards() {
        var kept = Set<String>()
        if let view = turnViews.last(where: { $0.answer.cards.contains { $0.card is AIChatEmailCard } }),
           let email = view.answer.cards.last(where: { $0.card is AIChatEmailCard }) { kept.insert(email.id) }
        if let view = turnViews.last(where: { $0.answer.cards.contains { $0.card is AIChatEventCard } }) {
            kept.formUnion(view.answer.cards.filter { $0.card is AIChatEventCard }.map(\.id))
        }
        for view in turnViews { view.answer.supersedeCards(keeping: kept) }
    }
    /// Keeps a turn's email or event as it now reads, for the model's follow-ups.
    private func setDraft(_ draft: AIChatDraft, step: String, turn id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        if let at = turns[index].drafts.firstIndex(where: { $0.id == step }) { turns[index].drafts[at].draft = draft }
        else { turns[index].drafts.append((step, draft)) }
    }
    private func ask(_ turn: AIChatTurn, history: [AIChatTurn], in view: AIChatTurnView) {
        let snapshot = self.snapshot, respond = self.respond
        answerTask = Task { [weak self, weak view] in
            var current = turn
            if current.snapshots.isEmpty {
                for page in turn.pages {
                    let read = await snapshot?(page)
                    current.snapshots.append(read ?? PageAssistant.Page(title: page.title, url: page.url?.absoluteString ?? "", selection: "", text: ""))
                }
            }
            guard !Task.isCancelled, let self else { return }
            if let index = self.turns.firstIndex(where: { $0.id == turn.id }) { self.turns[index].snapshots = current.snapshots }
            guard let respond else { self.finish(turn.id, text: "", error: PageAssistant.Failure.service("There’s no model to ask.")); return }
            var text = "", afterTools = false
            do {
                for try await event in respond(AIChatPrompt.messages(history: history, current: current)) {
                    guard !Task.isCancelled else { return }
                    switch event {
                    case .responded: view?.answer.responded()
                    case .thinking: view?.answer.thinkAgain()
                    case .text(let piece):
                        guard !piece.isEmpty else { continue }
                        // What the model wrote before its tools stays a paragraph of its own.
                        if afterTools, !text.isEmpty { text += "\n\n" }
                        afterTools = false
                        text += piece; view?.answer.receive(text)
                    case .step(let id, let step):
                        afterTools = true; view?.answer.setStep(id, step)
                        if let draft = step.draft { self.setDraft(draft, step: id, turn: turn.id); self.foldEarlierCards() }
                    }
                    self.layOutConversation(); self.animate()
                }
                guard !Task.isCancelled else { return }
                self.finish(turn.id, text: text, error: nil)
            } catch {
                guard !Task.isCancelled else { return }
                self.finish(turn.id, text: text, error: error)
            }
        }
    }
    private func finish(_ id: UUID, text: String, error: Error?) {
        answerTask = nil; composer.isAnswering = false
        guard let index = turns.firstIndex(where: { $0.id == id }), let view = turnViews.first(where: { $0.id == id }) else { return }
        turns[index].answer = text
        if let error {
            turns[index].failed = text.isEmpty
            view.answer.fail((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        } else if text.isEmpty && turns[index].drafts.isEmpty {
            turns[index].failed = true
            view.answer.fail("No answer came back.")
        } else { view.answer.finish() }
        updateRegenerate(); layOutConversation(); animate()
    }
    /// Stops the answer where it is.
    func stop() {
        guard isAnswering, let turn = turns.last, let view = turnViews.last else { return }
        cancelAnswer()
        let text = view.answer.markdown
        if let index = turns.firstIndex(where: { $0.id == turn.id }) { turns[index].answer = text }
        if text.isEmpty { turns[turns.count-1].failed = true; view.answer.fail("Stopped.") } else { view.answer.finish() }
        updateRegenerate(); layOutConversation(); animate()
    }
    private func cancelAnswer() { answerTask?.cancel(); answerTask = nil; composer.isAnswering = false }
    /// Asks the last question again, with the pages as they read then.
    private func regenerate(_ id: UUID) {
        guard !isAnswering, let last = turns.last, last.id == id, let old = turnViews.last else { return }
        land()
        turns.removeLast(); old.removeFromSuperview(); turnViews.removeLast()
        foldEarlierCards()
        var turn = AIChatTurn(parts: last.parts, pages: last.pages)
        turn.snapshots = last.snapshots
        turns.append(turn)
        let view = AIChatTurnView(turn, thinking: true)
        view.applyColors(colors); configure(view, for: turn.id)
        stack.addSubview(view); turnViews.append(view)
        composer.isAnswering = true
        layOutConversation(); followsAnswer = true; view.answer.beginThinking()
        ask(turn, history: Array(turns.dropLast()), in: view)
    }
    private func updateRegenerate() {
        for (index, view) in turnViews.enumerated() { view.answer.canRegenerate = index == turnViews.count-1 }
    }

    // MARK: Layout and motion

    private var composerWidth: CGFloat { max(0, bounds.width-2*AIChatStyle.composerInset) }
    override func layout() {
        super.layout()
        let width = bounds.width
        newChatButton.frame = NSRect(x: 13.5, y: AIChatStyle.headerIconMid-14, width: 28, height: 28)
        closeButton.frame = NSRect(x: width-41, y: AIChatStyle.headerIconMid-14, width: 28, height: 28)
        hairline.frame = NSRect(x: 0, y: AIChatStyle.headerHeight-0.5, width: width, height: 0.5)
        scroll.frame = NSRect(x: 0, y: AIChatStyle.headerHeight, width: width, height: max(0, bounds.height-AIChatStyle.headerHeight))
        flightLayer.frame = bounds
        placeComposer()
        layOutConversation()
    }
    private func placeComposer() {
        let height = composer.currentHeight
        composer.frame = NSRect(x: AIChatStyle.composerInset, y: bounds.height-AIChatStyle.composerInset-height, width: composerWidth, height: height)
        // The scroller ends just above the composer rather than running on behind it.
        let under = max(0, scroll.frame.maxY-composer.frame.minY+AIChatStyle.scrollerGap)
        if scroll.scrollerInsets.bottom != under { scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: under, right: 0) }
        // The @ menu keeps above it as it grows.
        placeMentionMenu()
    }
    /// The exchanges top to bottom, with room under the last so the end of it can scroll up clear
    /// of the composer.
    private func layOutConversation() {
        let width = scroll.contentSize.width
        guard width > 0 else { return }
        var y = AIChatStyle.contentTop
        for view in turnViews {
            let height = view.place(width: width, composerWidth: composerWidth)
            view.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height+AIChatStyle.turnGap
        }
        let bottom = turnViews.isEmpty ? 0 : y-AIChatStyle.turnGap+composer.targetHeight+AIChatStyle.composerInset+AIChatStyle.followRoom
        let viewport = scroll.contentSize.height
        let height = max(viewport, bottom)
        // A shorter conversation can pull the scroll back with it, which isn't the user's doing.
        if stack.frame.size != NSSize(width: width, height: height) { itself { stack.frame = NSRect(x: 0, y: 0, width: width, height: height) } }
        if let flight { place(flight) }
        // Not animating, the answer's end is brought into sight at once.
        if link == nil, flight == nil, followsAnswer, !liveScrolling, let last = turnViews.last { scroll(to: followTarget(for: last)) }
        updateHairline()
    }
    /// How far the conversation scrolls to show `view` to its end just above the composer, the end
    /// of the conversation, and never back up. Sending scrolls the question up only as far as it
    /// needs, leaving what came before in sight above it.
    func followTarget(for view: AIChatTurnView) -> CGFloat {
        let current = scroll.contentView.bounds.minY
        let visible = scroll.contentSize.height-(composer.targetHeight+AIChatStyle.composerInset+AIChatStyle.followRoom)
        return max(current, view.frame.maxY-visible)
    }
    /// The furthest the conversation scrolls.
    private var scrollLimit: CGFloat { max(0, stack.frame.height-scroll.contentSize.height) }
    /// The conversation scrolled, by the user or itself. Reaching the end while an answer comes in,
    /// whether by wheel, trackpad or scroller, it follows the answer again; scrolling up stops it.
    private func scrolled() {
        updateHairline()
        let current = scroll.contentView.bounds.minY
        defer { lastScroll = current }
        guard !scrollingItself, flight == nil, isAnswering || followsAnswer else { return }
        if current >= scrollLimit-1 {
            if !followsAnswer { followsAnswer = true; animate() }
        } else if current < lastScroll-0.5 { followsAnswer = false }
    }
    private func itself(_ change: () -> Void) {
        let was = scrollingItself; scrollingItself = true
        change(); scrollingItself = was
    }
    /// Lifts the question and its pages off the composer to their places, scrolling the
    /// conversation so they land at the top. As in Dia, the bubble rises from where the question
    /// was typed, starting as wide as the composer and drawing in to its own width ahead of the
    /// climb (90% of the way up in 0.17 s). The pages go with it, from the left of the composer
    /// to the right of the panel. The answer's "Thinking…" fades in as they land.
    private func liftOff(_ view: AIChatTurnView, text: NSRect, chips: [NSRect]) {
        let target = followTarget(for: view)
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            scroll(to: target); return
        }
        let landed = view.bubblePlace
        // The bubble's text over the typed question's first line, its left edge with the pages'.
        let left = composer.frame.minX+AIChatStyle.composerChipInset
        // Its width is worked out as it goes, from its landing place's right edge.
        let bubble = NSRect(x: left, y: text.minY-AIChatStyle.bubblePadding.height-(AIChatStyle.bubbleLineHeight-AIChatStyle.inputLineHeight)/2,
                            width: landed.width, height: landed.height)
        let flight = Flight(turn: view.id, bubble: bubble, chips: chips, scrollFrom: scroll.contentView.bounds.minY, scrollTo: target)
        view.isFlying = true
        // The conversation scrolls on its own meanwhile; its scroller would flash for it.
        scroll.hasVerticalScroller = false
        (view.chips as [NSView]+[view.bubble]).forEach(flightLayer.addSubview)
        lift.value = 0; lift.velocity = 0; lift.target = 1
        self.flight = flight
        place(flight)
        animate()
    }
    private func place(_ flight: Flight) {
        guard let view = turnViews.first(where: { $0.id == flight.turn }) else { self.flight = nil; return }
        let p = CGFloat(min(1, max(0, lift.value)))
        // Across sooner than up: Dia's bubble has drawn in by the time it's two thirds of the way.
        let across = 1-pow(1-p, 3)
        scroll(to: flight.scrollFrom+(flight.scrollTo-flight.scrollFrom)*p)
        // Where each lands in the panel once the scroll is done.
        let offset = NSPoint(x: scroll.frame.minX+view.frame.minX, y: scroll.frame.minY+view.frame.minY-flight.scrollTo)
        func landed(_ place: NSRect) -> NSRect { place.offsetBy(dx: offset.x, dy: offset.y) }
        func between(_ start: NSRect, _ end: NSRect) -> NSRect {
            NSRect(x: start.minX+(end.minX-start.minX)*across, y: start.minY+(end.minY-start.minY)*p,
                   width: start.width+(end.width-start.width)*across, height: start.height+(end.height-start.height)*p)
        }
        let bubbleEnd = landed(view.bubblePlace)
        // It keeps its right edge, so it draws in from the left.
        var bubbleStart = flight.bubble
        bubbleStart.size.width = max(bubbleEnd.width, bubbleEnd.maxX-bubbleStart.minX)
        view.bubble.frame = between(bubbleStart, bubbleEnd)
        view.bubble.fill.alphaValue = min(1, p*4)
        for (index, chip) in view.chips.enumerated() where index < view.chipPlaces.count {
            let end = landed(view.chipPlaces[index])
            chip.frame = between(index < flight.chips.count ? flight.chips[index] : end, end)
        }
        // The answer keeps its place under the bubble, coming in as they land.
        view.answer.frame.origin.y = view.answerPlace.minY+view.bubble.frame.minY-bubbleEnd.minY
        view.answer.alphaValue = min(1, max(0, (p-0.6)*2.5))
    }
    /// Puts a question still in the air in its place.
    private func land() {
        guard let flight else { return }
        self.flight = nil
        lift.value = 1; lift.velocity = 0
        scroll.hasVerticalScroller = true
        guard let view = turnViews.first(where: { $0.id == flight.turn }) else { flightLayer.subviews.forEach { $0.removeFromSuperview() }; return }
        scroll(to: flight.scrollTo)
        view.isFlying = false
        view.bubble.fill.alphaValue = 1; view.answer.alphaValue = 1
        (view.chips as [NSView]+[view.bubble]).forEach(view.addSubview)
        layOutConversation()
    }
    private func scroll(to y: CGFloat) {
        let point = NSPoint(x: 0, y: min(max(0, y), scrollLimit))
        guard scroll.contentView.bounds.origin != point else { return }
        itself { scroll.contentView.scroll(to: point); scroll.reflectScrolledClipView(scroll.contentView) }
    }

    func animate() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { settle(); return }
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common); self.link = link
    }
    /// Everything where it's going, for a panel that isn't animating.
    func settle() {
        link?.invalidate(); link = nil
        composer.settle(); land()
        turnViews.forEach { $0.answer.revealAll() }
        needsLayout = true
    }
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(0.05, now-(lastTick ?? now)); lastTick = now
        composer.step(dt); lift.step(dt)
        var moving = false
        for view in turnViews where view.answer.step(dt, now: now) { moving = true }
        placeComposer(); layOutConversation()
        if flight != nil && lift.isResting(within: 0.001) { land() }
        // Keeping up with the answer, a little of the way each frame so new lines glide into sight.
        if followsAnswer, flight == nil, !liveScrolling, let last = turnViews.last {
            let current = scroll.contentView.bounds.minY, target = followTarget(for: last)
            if target-current > 0.5 { scroll(to: current+(target-current)*min(1, dt*14)); moving = true }
            else if !isAnswering { followsAnswer = false }
        }
        if !moving && composer.isResting && flight == nil { link.invalidate(); self.link = nil }
    }
}

/// The chat's card, docked at the window's right edge like DevTools and on their springs.
@MainActor final class AIChatPanel {
    var slide = MotionSpring(0)
    var link: CADisplayLink?
    var lastTick: CFTimeInterval?
    let shadow = PageSurface(color: NSColor(hex: 0xFAFAFA), radius: PageAppearance.radius)
    let clip = PageSurface(color: NSColor(hex: 0xFAFAFA), radius: PageAppearance.radius)
    private struct Chat {
        let view: AIChatView
        var isOpen = false
    }
    private var chats: [UUID: Chat] = [:]
    private var tabID: UUID?
    var view: AIChatView? { tabID.flatMap { chats[$0]?.view } }
    var isOpen: Bool { tabID.flatMap { chats[$0]?.isOpen } ?? false }
    /// In-flight answers keep their own page driver. Background page reads share one pool.
    var activeTools: [AIChatBrowserTools] = []
    let reader: AIChatPageReader
    /// In the gap between the page and the chat: dragged, it resizes them.
    let handle = SplitHandle()
    var chosenWidth: CGFloat?
    private var theme: RiseTheme?
    var progress: CGFloat { CGFloat(slide.value) }
    init(host: @escaping () -> NSView? = { nil }) {
        reader = AIChatPageReader(host: host)
        shadow.layer?.cornerCurve = .continuous; clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true; clip.clipsToBounds = true
        shadow.addSubview(clip)
        shadow.isHidden = true; handle.isHidden = true
        handle.toolTip = "Drag to resize the chat"; handle.setAccessibilityLabel("Chat divider")
    }
    /// Switch both the conversation and its visibility as the window switches pages.
    func select(_ id: UUID?) {
        guard id != tabID else { return }
        if let view {
            view.putAway()
            view.removeFromSuperview()
            view.settle()
        }
        tabID = id
        if let view { mount(view) }
        link?.invalidate(); link = nil
        slide.target = isOpen ? 1 : 0
        slide.settle()
    }

    func createView(_ view: AIChatView, for id: UUID) {
        chats[id] = Chat(view: view)
        mount(view)
    }

    private func mount(_ view: AIChatView) {
        if let theme { view.applyColors(AIChatColors(theme)) }
        view.frame = clip.bounds
        clip.addSubview(view)
    }

    func setOpen(_ open: Bool) {
        guard let tabID else { return }
        chats[tabID]?.isOpen = open
        slide.target = open ? 1 : 0
    }

    func discardClosedTabs(_ tabs: [BrowserTab]) {
        for id in chats.keys where !tabs.contains(where: { $0.id == id }) {
            chats.removeValue(forKey: id)?.view.discard()
        }
    }

    func discardAll() {
        select(nil)
        chats.values.forEach { $0.view.discard() }
        chats.removeAll()
        reader.close()
    }
    /// Dia's 480 pt, or as dragged, never under its 320 pt nor leaving the page less than DevTools do.
    func width(room: CGFloat) -> CGFloat {
        let widest = max(AIChatStyle.minimumWidth, room-DevToolsPanel.minimumPageWidth-PageAppearance.inset)
        return min(max(chosenWidth ?? AIChatStyle.defaultWidth, AIChatStyle.minimumWidth), widest)
    }
    func applyTheme(_ theme: RiseTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        let colors = AIChatColors(theme)
        shadow.fill = colors.panel; clip.fill = colors.panel
        shadow.keroShadows = theme == .dark ? .dark : .light
        handle.applyTheme(theme)
        view?.applyColors(colors)
    }
    /// The docked sidebar's springs, which DevTools open and close on too.
    func configureOpen() { slide.configure(response: 0.185, bounce: 0.2) }
    func configureCollapse() { slide.configure(response: 0.17, bounce: 0.15) }
}

@MainActor extension BrowserController {
    func installAIChat() {
        let panel = aiChat
        root.addSubview(panel.shadow, positioned: .above, relativeTo: pageShadow)
        root.addSubview(panel.handle, positioned: .above, relativeTo: panel.shadow)
        if let width = preferences.object(forKey: AIChatStyle.widthKey) as? Double { panel.chosenWidth = CGFloat(width) }
        panel.applyTheme(theme)
        var start: CGFloat?
        panel.handle.onDrag = { [weak self, weak panel] distance in
            guard let self, let panel else { return }
            let from = start ?? panel.shadow.frame.width; start = from
            panel.chosenWidth = max(AIChatStyle.minimumWidth, from-distance)
            self.layoutAIChatMotion()
        }
        panel.handle.onDragEnd = { [weak self, weak panel] in
            start = nil
            guard let panel else { return }
            panel.chosenWidth = panel.shadow.frame.width
            self?.preferences.set(Double(panel.shadow.frame.width), forKey: AIChatStyle.widthKey)
        }
        panel.handle.onReset = { [weak self, weak panel] in
            guard let panel else { return }
            panel.chosenWidth = nil
            self?.preferences.removeObject(forKey: AIChatStyle.widthKey)
            self?.layoutAIChatMotion()
        }
    }

    private func makeAIChatView(for tabID: UUID) -> AIChatView {
        let view = AIChatView()
        view.onClose = { [weak self] in self?.closeAIChat() }
        view.onLeave = { [weak self] in
            guard let self, let page = self.selectedTab?.page.view else { return }
            self.window?.makeFirstResponder(page)
        }
        view.snapshot = { [weak self] page in
            guard let id = page.tabID, let tab = self?.tabs.first(where: { $0.id == id }) else { return nil }
            return try? await PageAssistant.snapshot(of: tab.page)
        }
        view.respond = { [weak self] messages in
            return AsyncThrowingStream { continuation in
                let task = Task { @MainActor in
                    guard let choice = self?.modelChoice, let panel = self?.aiChat,
                          let tools = self.map(AIChatBrowserTools.init(browser:)) else {
                        continuation.finish()
                        return
                    }
                    panel.activeTools.append(tools)
                    defer {
                        tools.driver.releaseAll()
                        panel.activeTools.removeAll { $0 === tools }
                    }
                    do {
                        try Task.checkCancellation()
                        var messages = messages
                        // Told about the tools, and the browser as it is now, where the model has them.
                        if AIChatModels.hasTools(choice), let system = messages.first?["content"] as? String {
                            messages[0]["content"] = system+"\n\n"+AIChatBrowserTools.instructions+"\n\n"+tools.context(chatTabID: tabID)
                        }
                        let model = AIChatModels.model(for: choice, messages: messages)
                        try await AIChatAgent.run(model, tools: tools.tools) { event in continuation.yield(event) }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        view.onStep = { [weak self] target in self?.openAIChatStep(target) }
        view.openEmail = { [weak self] draft in self?.openGmailCompose(draft) }
        view.addEvent = { [weak self] draft, calendar, button, added in self?.addAIChatEvent(draft, to: calendar, from: button, added: added) }
        view.preferences = preferences
        view.openPages = { [weak self] in
            guard let self else { return [] }
            return self.tabs.compactMap(self.aiChatAttachment)
        }
        view.providerMenu = { [weak self] in self?.makeAIProviderMenu() ?? NSMenuItem() }
        view.modelName = { [weak self] in
            guard let choice = self?.modelChoice else { return "" }
            return choice.modelName+(choice.provider == .openCode ? " via OpenCode" : " via \(choice.provider.title)")
        }
        return view
    }
    /// A tab the chat can read: a web page or a file.
    func aiChatAttachment(_ tab: BrowserTab) -> AIChatAttachment? {
        guard let url = tab.url, ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return AIChatAttachment(tabID: tab.id, title: tab.title, url: url, favicon: tab.favicon(for: theme))
    }
    /// A step's tab comes to the front; its page opens in a tab of its own, or the one it's open in.
    func openAIChatStep(_ target: AIChatStep.Target) {
        switch target {
        case .tab(let id): if tabs.contains(where: { $0.id == id }) { select(id) }
        case .url(let url): if let open = openTab(for: url) { select(open.id) } else { addTab(url: url) }
        }
    }
    /// The selected tab keeps its own chat, including its draft and open state.
    func refreshAIChatPage() {
        aiChat.select(selectedID)
        aiChat.discardClosedTabs(tabs)
        if aiChat.isOpen { aiChat.view?.setCurrentPage(selectedTab.flatMap(aiChatAttachment)) }
    }

    /// ⌘E: opens the chat beside the page, with the page attached, or closes it.
    @objc func toggleAIChat() { if aiChat.isOpen { closeAIChat() } else { openAIChat() } }
    func openAIChat() {
        guard let tab = selectedTab else { return }
        let panel = aiChat
        panel.select(tab.id)
        panel.applyTheme(theme)
        if panel.view == nil { panel.createView(makeAIChatView(for: tab.id), for: tab.id) }
        panel.view?.setCurrentPage(aiChatAttachment(tab))
        panel.configureOpen(); panel.setOpen(true)
        animateAIChat()
        panel.view?.composer.focus()
    }
    func closeAIChat() {
        let panel = aiChat
        guard panel.isOpen, let view = panel.view else { return }
        // Put away, it stops listening, and lets go of the pages it read out of sight.
        view.putAway()
        panel.reader.close()
        panel.configureCollapse(); panel.setOpen(false)
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: view), let page = selectedTab?.page.view {
            window?.makeFirstResponder(page)
        }
        animateAIChat()
    }

    /// Places the chat at the right of `bounds`, and returns how much of the window it takes from the page.
    func layoutAIChat(in bounds: NSRect, pageLeft: CGFloat) -> CGFloat {
        let panel = aiChat, progress = panel.progress
        panel.shadow.isHidden = progress <= 0
        guard progress > 0 else { panel.handle.isHidden = true; return 0 }
        let inset = PageAppearance.inset, width = panel.width(room: bounds.width-pageLeft-inset)
        let room = width+inset
        let docked = NSRect(x: bounds.maxX-inset-width, y: bounds.minY+inset, width: width, height: max(0, bounds.height-2*inset))
        panel.shadow.frame = docked.offsetBy(dx: room*(1-progress), dy: 0)
        panel.shadow.refreshOutline()
        panel.clip.frame = panel.shadow.bounds
        panel.view?.frame = panel.clip.bounds
        panel.handle.frame = NSRect(x: panel.shadow.frame.minX-inset, y: panel.shadow.frame.minY, width: inset, height: panel.shadow.frame.height)
        if panel.handle.isHidden { panel.handle.isHidden = false; panel.handle.refreshHover() }
        return max(0, room*progress)
    }

    private func animateAIChat() {
        let panel = aiChat
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.link?.invalidate(); panel.link = nil
            panel.slide.settle(); layoutAIChatMotion(); return
        }
        guard panel.link == nil else { return }
        panel.lastTick = CACurrentMediaTime()
        let link = root.displayLink(target: self, selector: #selector(tickAIChat(_:)))
        link.add(to: .main, forMode: .common); panel.link = link
        layoutAIChatMotion()
    }
    @objc private func tickAIChat(_ link: CADisplayLink) {
        let panel = aiChat
        let now = CACurrentMediaTime(), dt = min(0.05, now-(panel.lastTick ?? now)); panel.lastTick = now
        panel.slide.step(dt)
        if panel.slide.isResting(within: 0.001) {
            panel.slide.settle(); link.invalidate(); panel.link = nil
        }
        layoutAIChatMotion()
    }
    fileprivate func layoutAIChatMotion() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layoutChrome(); root.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }
}
