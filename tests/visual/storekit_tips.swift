import AppKit
import StoreKit
import StoreKitTest

/// Local Xcode transactions only. Never press a purchase button or call Product.purchase().
@main @MainActor
private enum SimulatedTips {
    private enum Failure: Error {
        case isolation, transaction, delivery, catalog, layout, capture
    }

    static func main() async {
        do {
            try await simulate()
        } catch {
            fputs("StoreKit local simulation failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func simulate() async throws {
        guard let bundleID = Bundle.main.bundleIdentifier, bundleID.hasPrefix("Wattson.TestRuntime."),
              let url = Bundle.main.url(forResource: "WattsonTips", withExtension: "storekit")
        else { throw Failure.isolation }
        let session = try SKTestSession(contentsOf: url)
        session.disableDialogs = true
        session.storefront = "CHN"
        session.locale = Locale(identifier: "zh_CN")
        guard session.disableDialogs, session.storefront == "CHN", session.allTransactions().isEmpty
        else { throw Failure.isolation }
        defer { session.clearTransactions() }

        let prices: [Decimal] = [6, 18, 38]
        guard AppStoreTips.productIDs.count == prices.count else { throw Failure.catalog }
        for (id, price) in zip(AppStoreTips.productIDs, prices) {
            let purchase = try await session.buyProduct(identifier: id)
            guard purchase.environment == .xcode, purchase.appBundleID == bundleID,
                  purchase.productType == .consumable, purchase.productID == id,
                  purchase.price == price, purchase.currency == Locale.Currency("CNY")
            else { throw Failure.transaction }
            try await finishDeliveredTip(purchase)
            print("StoreKit local simulation: verified and finished \(id), CNY \(price)")
        }
        guard session.allTransactions().count == prices.count else { throw Failure.transaction }
        for await _ in Transaction.unfinished { throw Failure.delivery }

        let catalog = try await Product.products(for: AppStoreTips.productIDs)
        let ordered = AppStoreTips.productIDs.compactMap { id in catalog.first { $0.id == id } }
        guard ordered.map(\.price) == prices else { throw Failure.catalog }
        _ = NSApplication.shared
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let panel = AppStoreTips()
            defer { panel.close() }
            panel.appearance = NSAppearance(named: appearance)
            panel.showProducts(catalog)
            guard let content = panel.contentView, let frame = content.superview else { throw Failure.layout }
            frame.layoutSubtreeIfNeeded()
            let buttons = descendants(content).compactMap { $0 as? NSButton }
                .filter { AppStoreTips.productIDs.contains($0.accessibilityIdentifier()) }
                .sorted { $0.frame.minX < $1.frame.minX }
            guard !panel.isVisible, buttons.map(\.title) == ordered.map(\.displayPrice),
                  buttons.allSatisfy({ $0.frame.width >= $0.fittingSize.width }) else { throw Failure.layout }
            if let output = CommandLine.arguments.dropFirst().first {
                guard let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { throw Failure.capture }
                frame.cacheDisplay(in: frame.bounds, to: bitmap)
                guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure.capture }
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("\(theme)-storekit-simulated.png"),
                               options: .atomic)
            }
        }
        print("StoreKit local simulation: \(ordered.map(\.displayPrice)), zero unfinished transactions")
    }

    private static func finishDeliveredTip(_ purchase: Transaction) async throws {
        // The local StoreKit daemon can return the simulated purchase before it delivers the update.
        for _ in 0..<50 {
            for await result in Transaction.unfinished {
                guard case .verified(let transaction) = result, transaction.id == purchase.id,
                      transaction.environment == .xcode, await AppStoreTips.finishTip(result)
                else { throw Failure.delivery }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.delivery
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
