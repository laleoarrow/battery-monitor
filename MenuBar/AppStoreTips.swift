#if WATTSON_APP_STORE
import AppKit
import StoreKit

@MainActor
final class AppStoreTips: NSPanel {
    static let productIDs = ["wattson.tip.small", "wattson.tip.medium", "wattson.tip.large"]
    private static weak var visiblePanel: AppStoreTips?
    private static var listener: Task<Void, Never>?

    private let choices = NSStackView()
    private let status = NSTextField(wrappingLabelWithString: "Loading prices…")
    private let closeButton = NSButton(title: "Close", target: nil, action: nil)
    private var products: [Product] = []
    private var loading: Task<Void, Never>?

    // An approved Ask to Buy request can arrive long after the sheet closed.
    static func start() {
        guard listener == nil else { return }
        listener = Task {
            for await result in Transaction.updates {
                await finishTip(result)
            }
        }
        Task {
            for await result in Transaction.unfinished {
                await finishTip(result)
            }
        }
    }

    @discardableResult
    static func finishTip(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result,
              transaction.productType == .consumable,
              productIDs.contains(transaction.productID) else { return false }
        await transaction.finish()
        guard transaction.revocationDate == nil else { return false }
        visiblePanel?.status.stringValue = "Thank you for supporting Wattson!"
        return true
    }

    static func present(from parent: NSWindow) {
        guard parent.attachedSheet == nil, visiblePanel == nil else { return }
        let panel = AppStoreTips()
        visiblePanel = panel
        parent.beginSheet(panel) { [weak panel] _ in
            panel?.loading?.cancel()
            if visiblePanel === panel { visiblePanel = nil }
        }
        panel.loadProducts()
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 350, height: 213),
                   styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Support Wattson"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isRestorable = false
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString:
            "Choose a one-time tip. All features are free, with or without a tip.")
        detail.alignment = .center
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.alignment = .center
        status.setAccessibilityIdentifier("settings.tip.status")
        choices.orientation = .horizontal
        choices.distribution = .fillEqually
        choices.spacing = 8
        closeButton.target = self
        closeButton.action = #selector(cancelOperation(_:))
        closeButton.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [heading, detail, choices, status, closeButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let contentView else { return }
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            detail.widthAnchor.constraint(equalToConstant: 298),
            choices.widthAnchor.constraint(equalToConstant: 298),
            choices.heightAnchor.constraint(equalToConstant: 30),
            status.widthAnchor.constraint(equalToConstant: 298),
            status.heightAnchor.constraint(greaterThanOrEqualToConstant: 30),
        ])
        initialFirstResponder = closeButton
    }

    override func cancelOperation(_ sender: Any?) {
        if closeButton.isEnabled { sheetParent?.endSheet(self) }
    }

    @objc private func loadProducts() {
        choices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard AppStore.canMakePayments else {
            status.stringValue = "Purchases are disabled on this Mac."
            return
        }
        status.stringValue = "Loading prices…"
        loading = Task { [weak self] in
            let catalog = try? await Product.products(for: Self.productIDs)
            guard !Task.isCancelled else { return }
            self?.showProducts(catalog ?? [])
        }
    }

    func showProducts(_ catalog: [Product]) {
        products = Self.productIDs.compactMap { id in
            catalog.first { $0.id == id && $0.type == .consumable }
        }
        guard !products.isEmpty else {
            status.stringValue = "The App Store couldn’t load tip options."
            choices.addArrangedSubview(NSButton(title: "Try Again", target: self, action: #selector(loadProducts)))
            return
        }
        status.stringValue = "Payments are handled by the App Store."
        for (index, product) in products.enumerated() {
            let button = NSButton(title: product.displayPrice, target: self, action: #selector(buy(_:)))
            button.tag = index
            button.setAccessibilityLabel("\(product.displayName), \(product.displayPrice)")
            button.setAccessibilityIdentifier(product.id)
            choices.addArrangedSubview(button)
        }
    }

    @objc private func buy(_ sender: NSButton) {
        guard closeButton.isEnabled, products.indices.contains(sender.tag) else { return }
        let product = products[sender.tag]
        setPurchasing(true)
        status.stringValue = "Waiting for the App Store…"
        Task {
            defer { setPurchasing(false) }
            do {
                let result: Product.PurchaseResult
                if #available(macOS 15.2, *) {
                    result = try await product.purchase(confirmIn: self)
                } else {
                    result = try await product.purchase()
                }
                switch result {
                case .success(let verification):
                    if !(await Self.finishTip(verification)) {
                        status.stringValue = "The purchase couldn’t be verified."
                    }
                case .pending:
                    status.stringValue = "Your tip is awaiting approval."
                case .userCancelled:
                    status.stringValue = "Purchase cancelled."
                @unknown default:
                    status.stringValue = "Check your purchase history for the result."
                }
            } catch {
                status.stringValue = "The App Store couldn’t complete your purchase."
            }
        }
    }

    private func setPurchasing(_ purchasing: Bool) {
        closeButton.isEnabled = !purchasing
        for case let button as NSButton in choices.arrangedSubviews {
            button.isEnabled = !purchasing
        }
    }
}
#endif
