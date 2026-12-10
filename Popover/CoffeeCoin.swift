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
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / 160
        layer.sublayerTransform = perspective
        rotor.frame = layer.bounds
        layer.addSublayer(rotor)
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
        let angle = CGFloat(front) * .pi
        rotor.transform = CATransform3DMakeRotation(angle, 0, 1, 0)
        if animated {
            let turn = CABasicAnimation(keyPath: "transform.rotation.y")
            turn.fromValue = angle - .pi
            turn.toValue = angle
            // Keep the outgoing face visible while the compositor queues this turn.
            turn.beginTime = rotor.convertTime(CACurrentMediaTime(), from: nil)
            turn.fillMode = .backwards
            turn.timingFunction = CAMediaTimingFunction(controlPoints: 0.38, 0.02, 0.28, 1)
            turn.duration = 0.72
            rotor.add(turn, forKey: "flip")
        }
    }

    func stop() { rotor.removeAnimation(forKey: "flip") }
}
