#if !WATTSON_APP_STORE
import AppKit
import CoreImage
import XCTest
@testable import Wattson

final class WeChatTipPanelTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    func testPanelDisplaysScannableCodeAndContactInBothAppearances() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/WeChatSupport.png")
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        func payload(_ image: CIImage) throws -> String {
            try XCTUnwrap((detector.features(in: image).first as? CIQRCodeFeature)?.messageString)
        }
        let original = try payload(XCTUnwrap(CIImage(contentsOf: url)))
        XCTAssertFalse(original.isEmpty)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = WeChatTipPanel(qrURL: url)
            defer { panel.close() }
            panel.appearance = NSAppearance(named: appearance)
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            let views = descendants(content)
            let qr = try XCTUnwrap(views.first { $0.identifier?.rawValue == "settings.tip.qr" })
            XCTAssertEqual(qr.bounds.size, NSSize(width: 204, height: 204))
            XCTAssertTrue(content.bounds.contains(qr.convert(qr.bounds, to: content)))
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let rendered = try payload(CIImage(cgImage: XCTUnwrap(bitmap.cgImage)))
            XCTAssertTrue(original == rendered, "The panel must preserve the supplied QR code")
            let email = try XCTUnwrap(views.compactMap { $0 as? NSTextField }
                .first { $0.stringValue == "624761994@qq.com" })
            XCTAssertEqual(email.attributedStringValue.attribute(.link, at: 0, effectiveRange: nil) as? URL,
                           URL(string: "mailto:624761994@qq.com"))
            XCTAssertEqual((panel.initialFirstResponder as? NSButton)?.title, "Close")
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testMissingResourceLeavesContactAndDismissalAvailable() throws {
        _ = NSApplication.shared
        let panel = WeChatTipPanel(qrURL: nil)
        defer { panel.close() }
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let views = descendants(content)
        XCTAssertFalse(views.contains { $0.identifier?.rawValue == "settings.tip.qr" })
        let labels = views.compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(labels.contains("The WeChat QR code is unavailable."))
        XCTAssertTrue(labels.contains("624761994@qq.com"))
        XCTAssertEqual((panel.initialFirstResponder as? NSButton)?.keyEquivalent, "\r")
        XCTAssertFalse(panel.isVisible)
    }
}
#endif
