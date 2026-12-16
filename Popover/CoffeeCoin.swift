import AppKit
import ImageIO

struct CoffeeApp {
    let name: String
    let image: NSImage?

    init(id: String, dark: Bool) {
        let url = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
#if !WATTSON_APP_STORE
        // The unified ChatGPT bundle still identifies as Codex. Its Finder
        // icon is the ChatGPT knot, but it ships both native Codex renditions.
        if id.lowercased() == "com.openai.codex" {
            name = "Codex"
            let asset = dark ? "icon-codex-dark-color" : "icon-codex-light"
            var bundle = url.flatMap { Bundle(url: $0) }
#if DEBUG
            if bundle == nil { bundle = .main } // Disposable capture bundle.
#endif
            if let file = bundle?.url(forResource: asset, withExtension: "png"),
               let source = CGImageSourceCreateWithURL(file as CFURL, nil),
               let icon = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: 64
               ] as CFDictionary) {
                image = NSImage(cgImage: icon, size: NSSize(width: 32, height: 32))
                return
            }
        } else {
            name = url?.deletingPathExtension().lastPathComponent ?? id
        }
#else
        name = url?.deletingPathExtension().lastPathComponent ?? id
#endif
        image = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

extension CATransformLayer {
    func installCoffeeRotor(in host: CALayer) {
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / 160
        host.sublayerTransform = perspective
        frame = host.bounds
        host.addSublayer(self)
    }

    func turnCoffeeFace(back: Bool, animated: Bool) {
        var target: CGFloat = back ? .pi : 0
        var start = target - .pi
        // On a hover reversal keep the signed angle, including the negative half-turn.
        if animated, let previous = animation(forKey: "flip") as? CABasicAnimation {
            if let current = presentation()?.transform {
                start = atan2(-current.m13, current.m11)
            } else if let queued = previous.fromValue as? NSNumber {
                // The pointer may leave before the compositor presents the first frame.
                start = CGFloat(queued.doubleValue)
            }
            if back && start < 0 { target = -.pi }
        }
        PopoverStyle.setWithoutAnimation {
            self.transform = CATransform3DMakeRotation(target, 0, 1, 0)
        }
        guard animated, abs(target - start) > 0.001 else {
            removeAnimation(forKey: "flip")
            return
        }
        let turn = CABasicAnimation(keyPath: "transform.rotation.y")
        turn.fromValue = start
        turn.toValue = target
        turn.beginTime = convertTime(CACurrentMediaTime(), from: nil)
        turn.fillMode = .backwards
        let fraction = Double(abs(target - start) / .pi)
        // A reversal is already in motion. Skip the slow lead-in of a full turn.
        turn.timingFunction = fraction < 0.999
            ? CAMediaTimingFunction(name: .easeOut)
            : CAMediaTimingFunction(controlPoints: 0.38, 0.02, 0.28, 1)
        turn.duration = max(0.20, 0.72 * fraction)
        add(turn, forKey: "flip")
    }
}

/// Two outward-facing surfaces share a single perspective transform. Backface
/// culling switches the visible app exactly at the edge, even on a dropped frame.
final class CoffeeCoin {
    let layer = CALayer()
    private let rotor = CATransformLayer()
    private let faces = [CAGradientLayer(), CAGradientLayer()]
    private let icons = [CALayer(), CALayer()]
    private let edge = CAGradientLayer()
    private var front = 0
    private var dark = false
    private(set) var displayedID: String?
    private(set) var isPlaceholder = false

    init() {
        layer.frame = CGRect(x: PopoverStyle.contentWidth - 28, y: 13, width: 28, height: 28)
        rotor.installCoffeeRotor(in: layer)
        edge.frame = CGRect(x: 13, y: 0, width: 2, height: 28)
        edge.cornerRadius = 1
        edge.transform = CATransform3DMakeRotation(.pi / 2, 0, 1, 0)
        rotor.addSublayer(edge)
        for index in faces.indices {
            let face = faces[index]
            face.frame = layer.bounds
            face.cornerRadius = 14
            face.borderWidth = 0.6
            face.isDoubleSided = false
            face.zPosition = index == 0 ? 1 : -1
            if index == 1 { face.transform = CATransform3DMakeRotation(.pi, 0, 1, 0) }
            face.startPoint = CGPoint(x: 0.25, y: 0)
            face.endPoint = CGPoint(x: 0.75, y: 1)
            face.locations = [0, 0.32, 0.7, 1]
            rotor.addSublayer(face)
            let icon = icons[index]
            icon.frame = layer.bounds.insetBy(dx: 2, dy: 2)
            icon.contentsGravity = .resizeAspect
            icon.contentsScale = 2
            face.addSublayer(icon)
        }
    }

    func refresh(tint: NSColor, matched: Bool, dark: Bool) {
        if self.dark != dark {
            self.dark = dark
            if let id = displayedID {
                icons[front].contents = nil
                show(id, animated: false)
            }
        }
        let well = PopoverStyle.well
        let rim = matched ? tint : PopoverStyle.neutral
        edge.colors = [NSColor.white.cgColor, rim.cgColor, PopoverStyle.wellBorder.cgColor, rim.cgColor]
        for face in faces {
            face.colors = [(well.blended(withFraction: 0.33, of: .white) ?? well).cgColor, well.cgColor,
                           (well.blended(withFraction: 0.12, of: rim) ?? well).cgColor, well.cgColor]
            face.borderColor = rim.withAlphaComponent(matched ? 0.48 : 0.25).cgColor
        }
        layer.opacity = matched ? 1 : 0.54
    }

    func show(_ id: String?, animated: Bool) {
        // Launch Services may only know the icon after the app first launches.
        guard id != displayedID || icons[front].contents == nil || (isPlaceholder && id != nil && !animated) else { return }
        displayedID = id
        let artwork = id.flatMap { CoffeeApp(id: $0, dark: dark).image }
        isPlaceholder = artwork == nil
        let image = artwork ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        var rect = CGRect(x: 0, y: 0, width: 48, height: 48)
        if animated { front = 1 - front }
        icons[front].contents = image?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        rotor.turnCoffeeFace(back: front == 1, animated: animated)
    }

    func stop() { rotor.removeAnimation(forKey: "flip") }
}
