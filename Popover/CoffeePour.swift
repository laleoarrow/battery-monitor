import AppKit

/// Cup, free surface, jet and trough share one normalized Core Animation timeline.
enum CoffeePour {
    static let duration = 2.52
    static let cupCenter = CGPoint(x: 14, y: 27)
    static let trough = CGRect(x: 37, y: 14, width: PopoverStyle.contentWidth - 74, height: 26)

    struct Frame {
        let transform: CATransform3D
        let inCup: CGPath
        let steam: CGFloat
        let stream: CGPath
        let streamWidth: CGFloat
        let liquid: CGPath
    }

    /// In cup coordinates, a level surface in the room has slope −tan(tilt).
    /// Pin its right end to the lip during overflow. The bowl clips both ends.
    static func waterline(depth: CGFloat, slope: CGFloat, ripple: CGFloat) -> CGPath {
        let right = max(8.3, depth - 7.6 * slope)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 6.2, y: right + 15.2 * slope))
        path.addCurve(to: CGPoint(x: 21.4, y: right),
                      control1: CGPoint(x: 11.2, y: right + 10.2 * slope - ripple),
                      control2: CGPoint(x: 16.4, y: right + 5 * slope + ripple))
        path.addLine(to: CGPoint(x: 21.4, y: 42))
        path.addLine(to: CGPoint(x: 6.2, y: 42))
        path.closeSubpath()
        return path
    }

    static func fill(width: CGFloat) -> CGPath {
        let rect = CGRect(x: 0, y: 0, width: width, height: trough.height)
        return CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil)
    }

    static func frame(_ t: CGFloat, initialWidth: CGFloat = 0) -> Frame {
        func phase(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            min(1, max(0, (t - start) / (end - start)))
        }
        func ease(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            let x = phase(start, end)
            return x * x * (3 - 2 * x)
        }
        let lift = ease(0, 0.23) - ease(0.69, 0.90)
        let tilt = 0.68 * ease(0.035, 0.31) + 0.39 * ease(0.28, 0.63) - 1.07 * ease(0.62, 0.87)
        var pose = CGAffineTransform(translationX: 9 * lift, y: -11 * lift)
        pose = pose.rotated(by: tilt)
        let tip = CGPoint(x: 9.4, y: -3.6).applying(pose)
        let lip = CGPoint(x: cupCenter.x + tip.x, y: cupCenter.y + tip.y)

        // The first surge lags the lift. The smaller return surge dies out
        // after the ceramic stops, leaving less liquid than at the start.
        let surge = ease(0, 0.07) - ease(0.17, 0.29)
        let settle = ease(0.68, 0.80) - ease(0.81, 1)
        let slosh = 0.19 * surge * sin(11 * .pi * t) + 0.25 * settle * sin(14 * .pi * (t - 0.73))
        let ripple = 1.6 + 3.1 * sin(12 * .pi * t) * (surge + settle) + 1.2 * sin(9 * .pi * t) * lift
        let depth = 11.9 + 4.3 * (ease(0.28, 0.64) + (initialWidth > 0 ? 1 - ease(0, 0.17) : 0))
        let water = waterline(depth: depth, slope: tan(tilt) + slosh, ripple: ripple)

        // Advance the head and then the tail along a short ballistic arc.
        let head = phase(0.207, 0.283)
        let tail = phase(0.69, 0.771)
        let progress = ease(0.28, 0.85)
        let surface = max(progress, min(1, initialWidth / 10))
        let landing = CGPoint(x: trough.minX + 10, y: trough.maxY - 1 - 16 * surface)
        let dx = landing.x - lip.x
        let dy = landing.y - lip.y
        func point(_ u: CGFloat) -> CGPoint {
            CGPoint(x: lip.x + dx * u, y: lip.y + dy * u * u)
        }
        let stream = CGMutablePath()
        stream.move(to: point(tail))
        stream.addQuadCurve(to: point(head), control: CGPoint(
            x: lip.x + dx * (tail + head) / 2, y: lip.y + dy * tail * head))
        let width = 2.05 * (ease(0.207, 0.285) - ease(0.65, 0.772))

        // A refill extends the existing meniscus only after the stream reaches the trough.
        let liquid = initialWidth > 0
            ? fill(width: initialWidth + (trough.width - initialWidth) * progress)
            : firstPour(progress: progress, ease: ease)
        return Frame(transform: CATransform3DMakeAffineTransform(pose), inCup: water,
                     steam: 1 - ease(0, 0.15) + ease(0.86, 1), stream: stream,
                     streamWidth: width, liquid: liquid)
    }

    private static func firstPour(progress: CGFloat, ease: (CGFloat, CGFloat) -> CGFloat) -> CGPath {
        // Impact wets the floor in both directions before the level rises.
        let h = trough.height
        let left = 10 * (1 - ease(0.28, 0.36))
        let right = 10 + (trough.width - 10) * ease(0.28, 0.84)
        let level = h * (1 - progress) - 3 * ease(0.28, 0.34)
        let crest = 4.2 * (ease(0.28, 0.40) - ease(0.66, 0.86))
        let nose = min((right - left) * 0.45, 28 * (1 - ease(0.70, 0.84)))
        let shoulder = right - nose
        let surface = min(h, level + crest)
        let wave = CGMutablePath()
        wave.move(to: CGPoint(x: left, y: h))
        wave.addLine(to: CGPoint(x: left, y: level))
        wave.addCurve(to: CGPoint(x: shoulder, y: surface),
                      control1: CGPoint(x: left + (shoulder - left) * 0.34, y: level - crest),
                      control2: CGPoint(x: shoulder - (shoulder - left) * 0.21, y: level + 1.6 * crest))
        wave.addCurve(to: CGPoint(x: right, y: h),
                      control1: CGPoint(x: shoulder + nose * 0.48, y: surface - 0.2 * crest),
                      control2: CGPoint(x: right - nose * 0.36, y: h))
        wave.closeSubpath()
        return wave
    }

    static func play(cup: CoffeeCup, stream: CAShapeLayer, liquid: CAShapeLayer, initialWidth: CGFloat) {
        let frames = (0...150).map { frame(CGFloat($0) / 150, initialWidth: initialWidth) }
        let start = CACurrentMediaTime()
        func animate(_ layer: CALayer, _ key: String, _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.duration = duration
            animation.beginTime = layer.convertTime(start, from: nil)
            animation.fillMode = .backwards
            layer.add(animation, forKey: key)
        }
        cup.water.removeAnimation(forKey: "sway")
        animate(cup.layer, "transform", frames.map { NSValue(caTransform3D: $0.transform) })
        animate(cup.water, "path", frames.map(\.inCup))
        animate(cup.steam, "opacity", frames.map(\.steam))
        animate(stream, "path", frames.map(\.stream))
        animate(stream, "lineWidth", frames.map(\.streamWidth))
        animate(liquid, "path", frames.map(\.liquid))
        cup.sway(depth: 16.2, begin: start + duration)
    }
}

/// Articulated version of the same three SVG contours used in Settings.
final class CoffeeCup {
    let layer = CALayer()
    let water = CAShapeLayer()
    let steam = CAShapeLayer()
    private let outline = CAShapeLayer()

    init() {
        layer.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        layer.position = CoffeePour.cupCenter
        let clip = CAShapeLayer()
        clip.path = ModuleIconArtwork.coffeeBowl
        clip.frame = layer.bounds
        water.frame = layer.bounds
        water.mask = clip
        water.lineWidth = 0.85
        layer.addSublayer(water)
        let body = CGMutablePath()
        body.addPath(ModuleIconArtwork.coffeeHandle)
        body.addPath(ModuleIconArtwork.coffeeBowl)
        outline.path = body
        steam.path = ModuleIconArtwork.coffeeSteam
        for stroke in [outline, steam] {
            stroke.frame = layer.bounds
            stroke.fillColor = nil
            stroke.lineCap = .round
            stroke.lineJoin = .round
            layer.addSublayer(stroke)
        }
    }

    func refresh(tint: NSColor, contrast: Bool) {
        outline.strokeColor = PopoverStyle.neutral.cgColor
        steam.strokeColor = tint.cgColor
        outline.lineWidth = contrast ? 1.75 : 1.45
        steam.lineWidth = outline.lineWidth
        water.fillColor = tint.withAlphaComponent(contrast ? 1 : 0.58).cgColor
        water.strokeColor = tint.cgColor
    }

    func setLevel(poured: Bool, animated: Bool) {
        let depth: CGFloat = poured ? 16.2 : 11.9
        water.path = CoffeePour.waterline(depth: depth, slope: 0, ripple: 1.6)
        if !animated {
            water.removeAnimation(forKey: "sway")
        } else if water.animation(forKey: "sway") == nil {
            sway(depth: depth, begin: CACurrentMediaTime())
        }
    }

    func sway(depth: CGFloat, begin: CFTimeInterval) {
        let motion = CAKeyframeAnimation(keyPath: "path")
        motion.values = (0...24).map { index -> CGPath in
            let phase = CGFloat(index) * .pi / 12
            return CoffeePour.waterline(depth: depth, slope: 0.105 * sin(phase),
                                        ripple: 1.6 * cos(phase) + 1.5 * sin(phase * 2))
        }
        motion.beginTime = water.convertTime(begin, from: nil)
        motion.duration = 3.6
        motion.repeatCount = .infinity
        water.add(motion, forKey: "sway")
    }

    func stop() {
        layer.removeAllAnimations()
        steam.removeAllAnimations()
        water.removeAllAnimations()
    }
}
