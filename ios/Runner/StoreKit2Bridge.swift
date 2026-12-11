import Flutter
import StoreKit
import UIKit

@available(iOS 15.0, *)
final class StoreKit2Bridge {
    private static var retained: StoreKit2Bridge?
    private static var registered = false
    private let channel: FlutterMethodChannel
    private var products: [String: Product] = [:]
    private var updatesTask: Task<Void, Never>?

    static func register(messenger: FlutterBinaryMessenger) {
        guard !registered else { return }
        registered = true
        retained = StoreKit2Bridge(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "com.aeterna.app/storekit2", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(FlutterError(code: "STOREKIT_BRIDGE_UNAVAILABLE", message: nil, details: nil))
                return
            }
            Task { @MainActor in
                await self.handle(call: call, result: result)
            }
        }
        updatesTask = Task { @MainActor [weak self] in
            await self?.observeUpdates()
        }
    }

    private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) async {
        switch call.method {
        case "loadProducts":
            let ids = (call.arguments as? [String]) ?? []
            do {
                let loaded = try await Product.products(for: ids)
                products = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
                result(loaded.map(productMap))
            } catch {
                result(FlutterError(code: "STOREKIT_PRODUCTS_FAILED", message: error.localizedDescription, details: nil))
            }
        case "purchase":
            guard let args = call.arguments as? [String: String], let productId = args["productId"], let tokenString = args["appAccountToken"], let token = UUID(uuidString: tokenString), let product = products[productId] else {
                result(FlutterError(code: "STOREKIT_PURCHASE_ARGUMENTS", message: "Produto ou appAccountToken inválido.", details: nil))
                return
            }
            do {
                switch try await product.purchase(options: [.appAccountToken(token)]) {
                case .success(let verification):
                    switch verification {
                    case .verified(let transaction):
                        result(["status": "purchased", "transactionId": String(transaction.id), "originalTransactionId": String(transaction.originalID), "signedTransaction": verification.jwsRepresentation])
                    case .unverified(_, let error):
                        result(FlutterError(code: "STOREKIT_UNVERIFIED_TRANSACTION", message: error.localizedDescription, details: nil))
                    }
                case .pending:
                    result(["status": "pending"])
                case .userCancelled:
                    result(["status": "cancelled"])
                @unknown default:
                    result(["status": "unknown"])
                }
            } catch {
                result(FlutterError(code: "STOREKIT_PURCHASE_FAILED", message: error.localizedDescription, details: nil))
            }
        case "finishTransaction":
            guard let transactionId = call.arguments as? String, let id = UInt64(transactionId) else {
                result(FlutterError(code: "STOREKIT_TRANSACTION_ID", message: nil, details: nil))
                return
            }
            for await verification in Transaction.all {
                guard case .verified(let transaction) = verification else { continue }
                if transaction.id == id {
                    await transaction.finish()
                    break
                }
            }
            result(true)
        case "restore":
            do {
                try await AppStore.sync()
                var restored: [[String: String]] = []
                for await verification in Transaction.currentEntitlements {
                    if case .verified(let transaction) = verification {
                        restored.append(["transactionId": String(transaction.id), "signedTransaction": verification.jwsRepresentation])
                    }
                }
                result(restored)
            } catch {
                result(FlutterError(code: "STOREKIT_RESTORE_FAILED", message: error.localizedDescription, details: nil))
            }
        case "manageSubscriptions":
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
                result(FlutterError(code: "STOREKIT_SCENE_UNAVAILABLE", message: nil, details: nil))
                return
            }
            do {
                try await AppStore.showManageSubscriptions(in: scene)
                result(true)
            } catch {
                result(FlutterError(code: "STOREKIT_MANAGE_FAILED", message: error.localizedDescription, details: nil))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func observeUpdates() async {
        for await verification in Transaction.updates {
            guard case .verified(let transaction) = verification else { continue }
            channel.invokeMethod("transactionUpdate", arguments: [
                "transactionId": String(transaction.id),
                "signedTransaction": verification.jwsRepresentation,
            ])
        }
    }

    private func productMap(_ product: Product) -> [String: Any] {
        var map: [String: Any] = ["id": product.id, "displayPrice": product.displayPrice, "displayName": product.displayName, "description": product.description]
        if let period = product.subscription?.subscriptionPeriod {
            map["periodValue"] = period.value
            switch period.unit {
            case .day: map["periodUnit"] = "day"
            case .week: map["periodUnit"] = "week"
            case .month: map["periodUnit"] = "month"
            case .year: map["periodUnit"] = "year"
            @unknown default: map["periodUnit"] = "unknown"
            }
        }
        return map
    }
}
