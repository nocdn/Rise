import AppKit
import CoreText
import RiseCore

/// Single-line AppKit renderer for the Torph word and character morph used by the iOS toast.
/// MIT © 2025 Lochie Axon. See Torph-LICENSE.txt.
@MainActor final class TorphLabel: FlippedView {
    private static let duration = 0.2
    private static let easing = CAMediaTimingFunction(controlPoints: 0.19, 1, 0.22, 1)
    private var text = ""
    private var font: NSFont?
    private var color = NSColor.clear
    private var segments: [TorphText.Segment] = []
    private var fragments: [String: Ink] = [:]

    func settle() {
        let active = Set(fragments.values)
        for child in subviews {
            if let fragment = child as? Ink, active.contains(fragment) { fragment.layer?.removeAllAnimations() }
            else { child.removeFromSuperview() }
        }
    }

    func setText(_ value: String, font: NSFont, color: NSColor, animated: Bool) {
        if self.color != color {
            self.color = color
            fragments.values.forEach { $0.color = color }
        }
        if text == value, self.font == font { return }
        let canAnimate = animated && self.font == font && window != nil && !segments.isEmpty
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        text = value; self.font = font
        let diff = TorphText.diff(segments, to: value)
        let next = shape(diff.segments, font: font)
        if !canAnimate {
            subviews.forEach { $0.removeFromSuperview() }
            fragments = [:]
            for item in next { fragments[item.id] = install(item) }
            segments = diff.segments
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let oldOrder = segments.flatMap { diff.splits[$0.id] ?? [$0] }
        if !diff.splits.isEmpty {
            let shaped = Dictionary(uniqueKeysWithValues: shape(oldOrder, font: font).map { ($0.id, $0) })
            for (id, parts) in diff.splits {
                guard let old = fragments.removeValue(forKey: id) else { continue }
                let pose = old.layer!.presentation() ?? old.layer!
                let dx = pose.position.x-old.layer!.position.x
                let dy = pose.position.y-old.layer!.position.y
                for part in parts {
                    guard let item = shaped[part.id] else { continue }
                    let child = install(item)
                    child.frame = child.frame.offsetBy(dx: dx, dy: dy)
                    child.layer?.opacity = pose.opacity
                    fragments[part.id] = child
                }
                old.removeFromSuperview()
            }
        }

        let old = fragments
        let poses = old.mapValues { Pose($0) }
        let newIDs = diff.segments.map(\.id), oldIDs = oldOrder.map(\.id)
        let surviving = Set(newIDs).intersection(old.keys)
        segments = diff.segments; fragments = [:]
        for item in next {
            let child = old[item.id] ?? install(item)
            child.place(item)
            fragments[item.id] = child
        }
        for (index, id) in newIDs.enumerated() {
            guard let child = fragments[id], let layer = child.layer else { continue }
            let to = layer.position
            if let pose = poses[id] {
                Self.move(layer, from: pose.position, to: to, scale: 1, endScale: 1)
                if pose.opacity < 1 { Self.fade(layer, from: pose.opacity, to: 1, fraction: 0.25) }
            } else {
                var from = to
                if let anchor = TorphText.nearestAnchor(at: index, ids: newIDs, persistent: surviving),
                   let pose = poses[anchor], let target = fragments[anchor]?.layer?.position {
                    from.x += pose.position.x-target.x; from.y += pose.position.y-target.y
                }
                Self.move(layer, from: from, to: to, scale: 0.95, endScale: 1)
                Self.fade(layer, from: 0, to: 1, fraction: 0.5, delay: Self.duration*0.25)
            }
        }
        let exiting = oldIDs.enumerated().compactMap { index, id -> Ink? in
            guard !surviving.contains(id), let child = old[id], let layer = child.layer, let pose = poses[id] else { return nil }
            var to = pose.position
            if let anchor = TorphText.nearestAnchor(at: index, ids: oldIDs, persistent: surviving, forwardFirst: true),
               let before = poses[anchor]?.frame, let after = fragments[anchor]?.frame {
                to.x += after.minX-before.minX; to.y += after.minY-before.minY
            }
            layer.removeAllAnimations()
            layer.position = pose.position; layer.opacity = 0; layer.transform = CATransform3DIdentity
            Self.move(layer, from: pose.position, to: to, scale: pose.scale, endScale: 0.95)
            Self.fade(layer, from: pose.opacity, to: 0, fraction: 0.25)
            return child
        }
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { exiting.forEach { $0.removeFromSuperview() } }
        }
    }

    private func install(_ item: Shaped) -> Ink {
        let view = Ink(frame: item.frame)
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        view.color = color
        view.place(item)
        addSubview(view)
        return view
    }

    private struct Shaped {
        let id: String
        let frame: CGRect
        let path: CGPath
    }

    private func shape(_ segments: [TorphText.Segment], font: NSFont) -> [Shaped] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: segments.map(\.text).joined(),
                                                                      attributes: [.font: font]))
        let layout = NSLayoutManager()
        let height = layout.defaultLineHeight(for: font)
        let top = (bounds.height-height)/2
        let baseline = top+layout.defaultBaselineOffset(for: font)
        var offset = 0
        let ranges = segments.map { segment in
            let range = NSRange(location: offset, length: segment.text.utf16.count)
            offset += range.length
            return range
        }
        let paths = segments.map { _ in CGMutablePath() }
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            let actualFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetStringIndices(run, CFRange(), &indices)
            for index in glyphs.indices {
                guard let part = ranges.firstIndex(where: { NSLocationInRange(indices[index], $0) }) else { continue }
                let point = positions[index]
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: point.x, ty: baseline-point.y)
                if let outline = CTFontCreatePathForGlyph(actualFont, glyphs[index], &transform) { paths[part].addPath(outline) }
            }
        }
        return segments.indices.map { index in
            let range = ranges[index], path = paths[index]
            let a = CTLineGetOffsetForStringIndex(line, range.location, nil)
            let b = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
            let box = CGRect(x: min(a, b), y: top, width: abs(b-a), height: height)
                .union(path.boundingBoxOfPath).insetBy(dx: -1, dy: -1)
            var translation = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            return Shaped(id: segments[index].id, frame: box, path: path.copy(using: &translation) ?? CGMutablePath())
        }
    }

    private struct Pose {
        let frame: CGRect
        let position: CGPoint
        let opacity: Float
        let scale: CGFloat

        @MainActor init(_ view: Ink) {
            let layer = view.layer!.presentation() ?? view.layer!
            frame = view.frame; position = layer.position; opacity = layer.opacity; scale = layer.transform.m11
        }
    }

    private static func move(_ layer: CALayer, from: CGPoint, to: CGPoint, scale: CGFloat, endScale: CGFloat) {
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: from); position.toValue = NSValue(point: to)
        let size = CABasicAnimation(keyPath: "transform.scale")
        size.fromValue = scale; size.toValue = endScale
        for animation in [position, size] {
            animation.duration = duration; animation.timingFunction = easing; animation.fillMode = .backwards
        }
        layer.add(position, forKey: "torph.position")
        layer.add(size, forKey: "torph.scale")
    }

    private static func fade(_ layer: CALayer, from: Float, to: Float, fraction: Double, delay: Double = 0) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from; fade.toValue = to
        fade.duration = duration*fraction; fade.timingFunction = CAMediaTimingFunction(name: .linear)
        fade.fillMode = .backwards
        if delay > 0 {
            fade.beginTime = delay
            let group = CAAnimationGroup()
            group.animations = [fade]; group.duration = delay+fade.duration
            layer.add(group, forKey: "torph.opacity")
        } else { layer.add(fade, forKey: "torph.opacity") }
    }

    private final class Ink: FlippedView {
        private var path: CGPath?
        var color = NSColor.clear { didSet { needsDisplay = true } }

        func place(_ item: Shaped) {
            path = item.path; frame = item.frame; needsDisplay = true
            layer?.removeAllAnimations(); layer?.opacity = 1; layer?.transform = CATransform3DIdentity
        }
        override func draw(_ dirtyRect: NSRect) {
            guard let path, let context = NSGraphicsContext.current?.cgContext else { return }
            color.setFill()
            context.addPath(path)
            context.fillPath()
        }
    }
}
