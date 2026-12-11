import UIKit

/// Encode → QR Code: the bar grows into a panel titled Encoded, with the code as its body, straight
/// on the panel in Light and on white in Dark, for a camera to read it there too.
final class EncodedPanel: UIView {
    static let title = "Encoded"
    private let header = PanelHeader(title: EncodedPanel.title)
    var closeButton: AnimatedSymbolButton { header.closeButton }
    var buttons: [UIButton] { [closeButton] }
    private let scroll = UIScrollView()
    /// The white the code sits on in Dark, wide enough round it for the quiet zone a scanner needs.
    let plate = UIView()
    let code = UIImageView()
    private(set) var payload: String?
    private var modules: CGImage?
    static let largestPlate: CGFloat = 280
    static let quietZone: CGFloat = 14
    /// The code's corners, concentric with the white's.
    static let codeRadius = MenuPanel.cornerRadius-quietZone

    override init(frame: CGRect) {
        super.init(frame: frame)
        closeButton.accessibilityLabel = "Close"
        scroll.alwaysBounceVertical = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        addSubview(scroll)
        addSubview(header)
        plate.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .clear }
        plate.layer.cornerRadius = MenuPanel.cornerRadius
        plate.layer.cornerCurve = .continuous
        plate.isAccessibilityElement = true
        plate.accessibilityTraits = .image
        scroll.addSubview(plate)
        plate.addSubview(code)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `payload`'s code, false if it makes none.
    @discardableResult func show(_ payload: String) -> Bool {
        guard let image = SelectionQRCode.image(for: payload) else { return false }
        self.payload = payload
        modules = image; code.image = nil
        plate.accessibilityLabel = "QR code"
        plate.accessibilityValue = payload
        setNeedsLayout(); layoutIfNeeded()
        scroll.setContentOffset(.zero, animated: false)
        return true
    }

    private static func contentWidth(_ width: CGFloat) -> CGFloat { 4*MenuPanel.tileSize(width: width).width+3*MenuPanel.spacing }
    private static func plateSide(_ width: CGFloat) -> CGFloat { min(contentWidth(width), largestPlate) }

    /// The header and the code.
    func naturalHeight(width: CGFloat) -> CGFloat { PanelHeader.height+MenuPanel.top+Self.plateSide(width) }

    func canPullToClose(at point: CGPoint, velocity: CGPoint) -> Bool {
        guard abs(velocity.y) > abs(velocity.x) else { return false }
        guard scroll.frame.contains(point) else { return true }
        let scrollable = scroll.contentSize.height > scroll.bounds.height+1
        return !scrollable || (scroll.contentOffset.y <= 1 && velocity.y > 0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: PanelHeader.height)
        scroll.frame = CGRect(x: 0, y: PanelHeader.height, width: bounds.width, height: max(0, bounds.height-PanelHeader.height))
        let side = Self.plateSide(bounds.width)
        if let modules {
            // A whole number of pixels a module, so every one is the same size, and the white as
            // wide as that makes it, so the code keeps the same distance from its edge all round.
            let scale = max(1, traitCollection.displayScale), count = CGFloat(modules.width)
            let pixels = max(1, floor((side-2*Self.quietZone)*scale/count)), codeSide = pixels*count/scale
            let fitted = codeSide+2*Self.quietZone
            func whole(_ value: CGFloat) -> CGFloat { (value*scale).rounded()/scale }
            plate.frame = CGRect(x: whole((bounds.width-fitted)/2), y: whole(MenuPanel.top+(side-fitted)/2), width: fitted, height: fitted)
            code.frame = CGRect(x: Self.quietZone, y: Self.quietZone, width: codeSide, height: codeSide)
            if code.image?.cgImage?.width != Int(pixels*count) || code.image?.scale != scale { code.image = Self.picture(modules, pixels: pixels, scale: scale) }
        }
        scroll.contentSize = CGSize(width: bounds.width, height: MenuPanel.top+side)
        scroll.alwaysBounceVertical = scroll.contentSize.height > scroll.bounds.height+0.5
    }

    /// The code at `pixels` a module, drawn in pixels so nothing rounds it to a size it isn't.
    private static func picture(_ modules: CGImage, pixels: CGFloat, scale: CGFloat) -> UIImage? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let side = pixels*CGFloat(modules.width)
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            context.cgContext.addPath(SelectionQRCode.path(for: modules, module: pixels, cornerRadius: codeRadius*scale))
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fillPath(using: .evenOdd)
        }
        return drawn.cgImage.map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
    }
}

@MainActor extension BrowserViewController {
    /// Encode → QR Code, from the selection's menu or a held link's: once the menu has gone, the
    /// bar grows into Encoded from the page, as it does for Font info; its X closes it back.
    func showEncoded(_ payload: String) {
        pendingEncoded = payload
        guard !isLinkContextMenuOpen else { return }
        DispatchQueue.main.async { [weak self] in self?.showPendingEncoded() }
    }

    func showPendingEncoded() {
        guard let payload = pendingEncoded else { return }
        pendingEncoded = nil
        guard allowsPeek, view.window != nil, !isPanelOpen, presentedViewController == nil, summarise == nil, !isTabSwitcherOpen,
              bottomBar.encoded.show(payload) else { return }
        openPanel(.encoded)
    }
}
