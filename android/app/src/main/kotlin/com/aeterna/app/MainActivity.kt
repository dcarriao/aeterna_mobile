package com.aeterna.app

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Log
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.aeterna.app/share"
    private val TAG = "AETERNA_SHARE"
    private var sharedImagePath: String? = null
    private val GOOGLE_CHANNEL = "com.aeterna.app/googleplay"
    private var googleChannel: MethodChannel? = null
    private lateinit var billingClient: BillingClient
    private val googleProducts = mutableMapOf<String, ProductDetails>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Log.d(TAG, "onNewIntent action=${intent.action} type=${intent.type}")
        handleIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getSharedImage") {
                Log.d(TAG, "getSharedImage -> ${sharedImagePath ?: "null"}")
                result.success(sharedImagePath)
                sharedImagePath = null
            } else {
                result.notImplemented()
            }
        }
        googleChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GOOGLE_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result -> handleGoogleCall(call, result) }
        }
        billingClient = BillingClient.newBuilder(this)
            .setListener(PurchasesUpdatedListener { billingResult, purchases -> onGooglePurchasesUpdated(billingResult, purchases) })
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
        connectGoogleBilling()
    }

    private fun connectGoogleBilling() {
        if (billingClient.isReady) return
        billingClient.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                Log.d("AETERNA_BILLING", "setup=${result.responseCode}")
            }

            override fun onBillingServiceDisconnected() {
                Log.d("AETERNA_BILLING", "service_disconnected")
            }
        })
    }

    private fun handleGoogleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadProducts" -> loadGoogleProducts(call.arguments as? List<*>, result)
            "purchase" -> launchGooglePurchase(call.arguments as? Map<*, *>, result)
            "queryPurchases" -> queryGooglePurchases(result)
            "manageSubscriptions" -> {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/account/subscriptions?package=$packageName")))
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun loadGoogleProducts(arguments: List<*>?, result: MethodChannel.Result) {
        val ids = arguments?.mapNotNull { it as? String } ?: emptyList()
        val products = ids.map { QueryProductDetailsParams.Product.newBuilder().setProductId(it).setProductType(BillingClient.ProductType.SUBS).build() }
        val params = QueryProductDetailsParams.newBuilder().setProductList(products).build()
        billingClient.queryProductDetailsAsync(params) { billingResult, queryResult ->
            if (billingResult.responseCode != BillingClient.BillingResponseCode.OK) {
                result.error("GOOGLE_PRODUCTS_FAILED", billingResult.debugMessage, null)
                return@queryProductDetailsAsync
            }
            googleProducts.clear()
            val maps = queryResult.productDetailsList.flatMap { detail ->
                googleProducts[detail.productId] = detail
                detail.subscriptionOfferDetails.orEmpty().map { offer ->
                    val phase = offer.pricingPhases.pricingPhaseList.firstOrNull()
                    mapOf("productId" to detail.productId, "basePlanId" to offer.basePlanId, "offerId" to (offer.offerId ?: ""), "offerToken" to offer.offerToken, "formattedPrice" to (phase?.formattedPrice ?: ""), "billingPeriod" to (phase?.billingPeriod ?: ""), "title" to detail.title, "description" to detail.description)
                }
            }
            result.success(maps)
        }
    }

    private fun launchGooglePurchase(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val productId = arguments?.get("productId") as? String
        val offerToken = arguments?.get("offerToken") as? String
        val accountId = arguments?.get("obfuscatedAccountId") as? String
        val product = productId?.let { googleProducts[it] }
        if (product == null || offerToken.isNullOrBlank() || accountId.isNullOrBlank()) {
            result.error("GOOGLE_PURCHASE_ARGUMENTS", "Produto, oferta ou conta inválidos.", null)
            return
        }
        val productParams = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(product).setOfferToken(offerToken).build()
        val flow = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(productParams)).setObfuscatedAccountId(accountId).build()
        val billingResult = billingClient.launchBillingFlow(this, flow)
        if (billingResult.responseCode == BillingClient.BillingResponseCode.OK) result.success(mapOf("status" to "launched")) else result.error("GOOGLE_PURCHASE_FAILED", billingResult.debugMessage, null)
    }

    private fun queryGooglePurchases(result: MethodChannel.Result) {
        val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
        billingClient.queryPurchasesAsync(params) { billingResult, purchases ->
            if (billingResult.responseCode != BillingClient.BillingResponseCode.OK) {
                result.error("GOOGLE_QUERY_FAILED", billingResult.debugMessage, null)
                return@queryPurchasesAsync
            }
            result.success(purchases.map(::purchaseMap))
        }
    }

    private fun onGooglePurchasesUpdated(result: BillingResult, purchases: List<Purchase>?) {
        if (result.responseCode == BillingClient.BillingResponseCode.USER_CANCELED) {
            googleChannel?.invokeMethod("purchaseUpdate", mapOf("status" to "cancelled"))
            return
        }
        if (result.responseCode != BillingClient.BillingResponseCode.OK || purchases == null) {
            googleChannel?.invokeMethod("purchaseUpdate", mapOf("status" to "error", "message" to result.debugMessage))
            return
        }
        purchases.forEach { googleChannel?.invokeMethod("purchaseUpdate", purchaseMap(it)) }
    }

    private fun purchaseMap(purchase: Purchase): Map<String, Any?> = mapOf(
        "status" to "purchase",
        "purchaseToken" to purchase.purchaseToken,
        "products" to purchase.products,
        "purchaseState" to purchase.purchaseState,
        "isAcknowledged" to purchase.isAcknowledged,
        "isAutoRenewing" to purchase.isAutoRenewing,
        "orderId" to purchase.orderId,
    )

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        val type = intent.type

        Log.d(TAG, "handleIntent action=$action type=$type")

        val handler: (Uri) -> Unit = { uri ->
            Log.d(TAG, "uri=$uri")
            val ext = extensionForMimeType(type) ?: "jpg"
            sharedImagePath = copyUriToTempFile(uri, ext)
            Log.d(TAG, "copied_path=${sharedImagePath ?: "FALHOU"}")
        }

        if (Intent.ACTION_SEND == action && type != null) {
            val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            if (uri != null) {
                val uriCount = if (intent.clipData != null) intent.clipData!!.itemCount else 0
                Log.d(TAG, "uri_count=${if (uriCount > 0) uriCount else 1}")

                if (uriCount > 0) {
                    for (i in 0 until uriCount) {
                        val itemUri = intent.clipData!!.getItemAt(i).uri
                        itemUri?.let { handler(it) }
                    }
                } else {
                    handler(uri)
                }
            }
        } else if (Intent.ACTION_SEND_MULTIPLE == action && type != null) {
            @Suppress("UNCHECKED_CAST")
            val uris = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            Log.d(TAG, "uri_count=${uris?.size ?: 0}")
            uris?.forEach { handler(it) }
        }
    }

    private fun extensionForMimeType(mimeType: String?): String? {
        if (mimeType == null) return null
        return when {
            mimeType.startsWith("video/") -> "mp4"
            mimeType.startsWith("image/png") -> "png"
            mimeType.startsWith("image/gif") -> "gif"
            mimeType.startsWith("image/webp") -> "webp"
            mimeType.startsWith("image/") -> "jpg"
            else -> null
        }
    }

    private fun copyUriToTempFile(uri: Uri, extension: String): String? {
        try {
            val inputStream = contentResolver.openInputStream(uri) ?: run {
                Log.e(TAG, "openInputStream falhou para uri=$uri")
                return null
            }
            val tempFile = File(cacheDir, "shared_android_${System.currentTimeMillis()}.$extension")
            Log.d(TAG, "size=${inputStream.available()}")
            val outputStream = FileOutputStream(tempFile)
            inputStream.use { input ->
                outputStream.use { output ->
                    input.copyTo(output)
                }
            }
            return tempFile.absolutePath
        } catch (e: Exception) {
            Log.e(TAG, "error=${e.message}")
            e.printStackTrace()
            return null
        }
    }
}
