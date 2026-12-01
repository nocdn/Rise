import AppKit

/// Gmail and Proton Mail share the list. Only Gmail's reader supplies verification codes.
@MainActor final class GmailTooltip: ListCard<GmailEmailRow> {
    private static let copyHint = "Copy code", copiedHint = "Copied code"
    let codeCard = TabTitleTooltip(frame: .zero)
    var codePasteboard = NSPasteboard.general
    private weak var codeRow: GmailEmailRow?
    private var pointerInside = false
    private var copyConfirmation: Task<Void, Never>?

    override init() {
        super.init()
        codeCard.titleLabel.font = .systemFont(ofSize: GmailEmailRow.subjectFontSize, weight: .medium)
        codeCard.hint.font = GmailEmailRow.previewFont
        codeCard.reservedHint = Self.copiedHint
        codeCard.setActionHint(Self.copyHint, animated: false)
        codeCard.onClick = { [weak self] in self?.copyCode() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    override func updateHover(at point: NSPoint?) {
        let insideList = containsPointer(at: point)
        let hovered = rowUnderPointer(at: point)
        let overCode = !insideList && pointerIsOverCode(at: point)
        let row = overCode ? codeRow : hovered
        highlight(row)
        if let row, let code = row.email.verificationCode, let host = codeCard.superview,
           let anchor = visibleAnchor(for: row, in: host) {
            let left = convert(bounds, to: host).maxX+TabHoverCards.gap
            if left+codeCard.widthToFit(title: code) <= host.bounds.maxX-8 {
                if row !== codeRow { dismissCode(animated: false) }
                codeRow = row
                codeCard.present(title: code, beside: anchor, left: left, pinned: false, theme: theme,
                                 hintColor: GmailEmailRow.previewColor(theme))
            } else { dismissCode() }
        } else { dismissCode() }
        codeCard.updateActionHover(at: point, color: GmailEmailRow.hoverColor(theme))
        let inside = insideList || overCode
        if inside != pointerInside {
            pointerInside = inside
            onPointer?(inside)
        }
    }

    /// The six-point gap stays interactive over the row and its copy card.
    private func pointerIsOverCode(at point: NSPoint?) -> Bool {
        guard key != nil, codeCard.isShown, let point, let host = codeCard.superview,
              let row = codeRow, let anchor = visibleAnchor(for: row, in: host) else { return false }
        let local = host.convert(point, from: nil)
        let card = codeCard.frame
        let edge = convert(bounds, to: host).maxX
        let top = min(anchor.minY, card.minY), bottom = max(anchor.maxY, card.maxY)
        let gap = NSRect(x: edge, y: top, width: max(0, card.minX-edge), height: bottom-top)
        return card.contains(local) || gap.contains(local)
    }

    private func visibleAnchor(for row: GmailEmailRow, in host: NSView) -> NSRect? {
        guard row.superview != nil else { return nil }
        let visible = row.visibleRect.intersection(row.bounds)
        return visible.isEmpty ? nil : row.convert(visible, to: host)
    }

    private func dismissCode(animated: Bool = true) {
        codeRow = nil
        copyConfirmation?.cancel(); copyConfirmation = nil
        if codeCard.isShown || !animated {
            codeCard.dismiss(animated: animated)
            codeCard.setActionHint(Self.copyHint, animated: false)
        }
    }

    private func copyCode() {
        guard codeRow?.copyCode(to: codePasteboard) == true else { return }
        codeCard.setActionHint(Self.copiedHint, animated: true)
        copyConfirmation?.cancel()
        copyConfirmation = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.codeCard.setActionHint(Self.copyHint, animated: true)
            self?.copyConfirmation = nil
        }
    }

    override func dismiss(animated: Bool = true) {
        pointerInside = false
        dismissCode(animated: false)
        super.dismiss(animated: animated)
    }
}
