import AppKit

/// Decorations only. The existing cup and duration buttons own all input.
final class DisplaySleepProgress {
    private let fill = CAGradientLayer()
    private let edge = CAShapeLayer()
    private let rail = CALayer()
    private let dot = CALayer()
    private let rim = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let width: CGFloat
    private var previous: CGFloat = 0
    private var style: Settings.CountdownStyle?
    private var moving: [CALayer] { [fill, edge, dot, ring] }

    init(track: CALayer, well: CALayer) {
        width = track.bounds.width
        for layer in [rail, fill, edge, dot] { track.addSublayer(layer) }
        rail.frame = CGRect(x: 12, y: 22, width: width - 24, height: 1.5)
        rail.cornerRadius = 0.75
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        dot.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        dot.cornerRadius = 2
        let curve = CGMutablePath()
        curve.move(to: CGPoint(x: -6, y: 0.8))
        curve.addCurve(to: CGPoint(x: -6, y: 25.2), control1: CGPoint(x: 1.5, y: 2),
                       control2: CGPoint(x: 1.5, y: 24))
        edge.path = curve
        edge.fillColor = nil
        for layer in [edge, dot] {
            layer.shadowOffset = .zero
            layer.shadowRadius = 2.5
            layer.shadowOpacity = 0.85
        }
        for layer in [rim, ring] {
            layer.frame = well.bounds
            layer.path = CGPath(ellipseIn: well.bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
            layer.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
            layer.fillColor = nil
            layer.lineWidth = 1.5
            layer.lineCap = .round
            well.addSublayer(layer)
        }
        hide()
    }

    func stop() {
        for layer in moving { layer.removeAnimation(forKey: "displaySleep") }
    }

    func hide() {
        stop()
        for layer in moving + [rail, rim] { layer.isHidden = true }
        previous = 0
        style = nil
    }

    func update(_ estimate: DisplaySleep, style choice: Settings.CountdownStyle,
                dark: Bool, animated: Bool) -> NSColor {
        let progress = estimate.fraction
        let duration = animated && previous > 0 && progress > 0 && choice == style && previous != progress
            ? (progress > previous ? 0.36 : 1.0) : 0
        if duration == 0 { stop() }
        let seconds = estimate.remaining
        let tone: NSColor
        if dark {
            tone = seconds <= 10 ? .systemOrange : seconds <= 30 ? .systemYellow :
                NSColor(srgbRed: 0.61, green: 0.81, blue: 1, alpha: 1)
        } else {
            tone = seconds <= 10 ? NSColor(srgbRed: 0.72, green: 0.23, blue: 0, alpha: 1) :
                seconds <= 30 ? NSColor(srgbRed: 0.56, green: 0.35, blue: 0, alpha: 1) :
                NSColor(srgbRed: 0.04, green: 0.35, blue: 0.67, alpha: 1)
        }
        let glass = choice == .glass
        fill.isHidden = choice == .ring
        edge.isHidden = !glass || progress == 0
        rail.isHidden = choice != .line
        dot.isHidden = rail.isHidden || progress == 0
        rim.isHidden = choice != .ring
        ring.isHidden = rim.isHidden
        let muted = (dark ? NSColor.white : .black).withAlphaComponent(0.15).cgColor
        rim.strokeColor = muted
        rail.backgroundColor = muted
        ring.strokeColor = tone.cgColor
        dot.backgroundColor = tone.cgColor
        edge.strokeColor = tone.withAlphaComponent(0.8).cgColor
        edge.shadowColor = tone.cgColor
        dot.shadowColor = tone.cgColor

        func move(_ layer: CALayer, _ key: String, to target: CGFloat) {
            let start = (layer.presentation() ?? layer).value(forKeyPath: key)
            layer.setValue(target, forKeyPath: key)
            guard duration > 0 else { return }
            let transition = CABasicAnimation(keyPath: key)
            transition.fromValue = start
            transition.toValue = target
            transition.duration = duration
            transition.timingFunction = CAMediaTimingFunction(name: progress > previous ? .easeOut : .linear)
            layer.add(transition, forKey: "displaySleep")
        }

        if choice == .ring {
            move(ring, "strokeEnd", to: progress)
        } else {
            let length = (glass ? width : rail.bounds.width) * progress
            fill.position = glass ? CGPoint(x: 0, y: 13) : CGPoint(x: 12, y: rail.frame.midY)
            fill.bounds.size.height = glass ? 26 : rail.bounds.height
            fill.cornerRadius = glass ? 8 : 0.75
            fill.startPoint = glass ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            fill.endPoint = glass ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
            fill.locations = glass ? [0, 0.08, 0.54, 1] : [0, 1]
            fill.colors = (glass ? [0.48, 0.30, 0.18, 0.26] : [0.35, 1]).map {
                tone.withAlphaComponent($0).cgColor
            }
            move(fill, "bounds.size.width", to: length)
            dot.position.y = rail.frame.midY
            move(glass ? edge : dot, "position.x", to: fill.position.x + length)
        }
        previous = progress
        style = choice
        return glass ? PopoverStyle.primaryText : tone
    }
}
