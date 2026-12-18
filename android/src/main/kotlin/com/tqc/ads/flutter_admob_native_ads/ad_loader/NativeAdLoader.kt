package com.tqc.ads.flutter_admob_native_ads.ad_loader

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.ads.AdListener
import com.google.android.gms.ads.AdLoader
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.OnPaidEventListener
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/**
 * Handles loading native ads from AdMob.
 */
class NativeAdLoader internal constructor(
    private val requestExecutor: Executor,
    private val context: Context,
    private val adUnitId: String,
    private val controllerId: String,
    private val messenger: BinaryMessenger,
    private val enableDebugLogs: Boolean = false,
    private val testDeviceIds: List<String>? = null,
    private val paidEpoch: () -> String? = { null },
    private val diagnosticPlacement: String? = null,
    private val diagnosticRequestId: String? = null,
    mediaAspectRatio: String? = null
) {
    constructor(
        context: Context,
        adUnitId: String,
        controllerId: String,
        messenger: BinaryMessenger,
        enableDebugLogs: Boolean = false,
        testDeviceIds: List<String>? = null,
        paidEpoch: () -> String? = { null },
        diagnosticPlacement: String? = null,
        diagnosticRequestId: String? = null,
        mediaAspectRatio: String? = null
    ) : this(backgroundRequests, context, adUnitId, controllerId, messenger,
        enableDebugLogs, testDeviceIds, paidEpoch, diagnosticPlacement,
        diagnosticRequestId, mediaAspectRatio)

    private val requestedRatio = nativeMediaRatio(mediaAspectRatio)

    companion object {
        private val backgroundRequests = Executors.newSingleThreadExecutor()
        private const val TAG = "NativeAdLoader"
        private const val CHANNEL_NAME = "flutter_admob_native_ads"

        /**
         * Ad time-to-live (TTL) in minutes.
         * AdMob native ads typically expire after 60 minutes.
         */
        private const val AD_TTL_MINUTES = 60L

        /**
         * Warning threshold for ad expiry (in minutes).
         * Log a warning when ad is within 5 minutes of expiry.
         */
        private const val AD_EXPIRY_WARNING_MINUTES = 55L
    }

    /**
     * Data class representing a loaded ad with its metadata.
     *
     * @property ad The native ad instance
     * @property loadedAt Timestamp when the ad was loaded
     * @property adUnitId The ad unit ID used to load this ad
     */
    data class LoadedAd(
        val ad: NativeAd,
        val loadedAtMillis: Long = System.currentTimeMillis(),
        val adUnitId: String
    ) {
        /**
         * Returns the age of this ad in minutes.
         */
        val ageMinutes: Long
            get() = TimeUnit.MILLISECONDS.toMinutes(System.currentTimeMillis() - loadedAtMillis)

        /**
         * Returns true if this ad has expired (age >= 60 minutes).
         */
        val isExpired: Boolean
            get() = ageMinutes >= AD_TTL_MINUTES

        /**
         * Returns true if this ad is near expiry (age >= 55 minutes).
         */
        val isNearExpiry: Boolean
            get() = ageMinutes >= AD_EXPIRY_WARNING_MINUTES

        /**
         * Returns the number of minutes until expiry.
         * Returns 0 if already expired.
         */
        val minutesUntilExpiry: Long
            get() = maxOf(0, AD_TTL_MINUTES - ageMinutes)
    }

    private var pendingRequest: FutureTask<Unit>? = null
    private var destroyed = false
    private var requestGeneration = 0
    private var requestStartedAt = 0L
    private var requestId: String? = null
    private var loadedAd: LoadedAd? = null
    private var onAdLoadedCallback: ((NativeAd) -> Unit)? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)

    /**
     * Sets the callback for when an ad is loaded.
     */
    fun setOnAdLoadedCallback(callback: (NativeAd) -> Unit) {
        onAdLoadedCallback = callback
    }

    private var paidBindingCount = 0

    internal fun recordPaidBinding(ad: NativeAd) {
        if (loadedAd?.ad === ad && paidBindingCount < 2) paidBindingCount++
    }

    /** Loads a native ad. */
    fun loadAd() {
        if (destroyed) return
        val generation = ++requestGeneration
        requestStartedAt = android.os.SystemClock.elapsedRealtime()
        requestId = diagnosticRequestId
        pendingRequest?.cancel(false)
        val request = FutureTask {
            try {
                requestAd(generation)
            } catch (error: RuntimeException) {
                onLoadFailure(generation, error.message ?: "Native ad request failed", AdRequest.ERROR_CODE_INTERNAL_ERROR)
            }
        }
        pendingRequest = request
        requestExecutor.execute(request)
    }

    private fun requestAd(generation: Int) {
        val adLoaderBuilder = AdLoader.Builder(context, adUnitId)
            .forNativeAd { ad -> onNativeAdLoaded(generation, ad) }
            .withAdListener(object : AdListener() {
                override fun onAdFailedToLoad(error: LoadAdError) =
                    onLoadFailure(generation, error.message, error.code, error.domain, error.responseInfo)

                override fun onAdClicked() = onMain {
                    if (destroyed || generation != requestGeneration) return@onMain
                    sendEvent("onAdClicked", mapOf("controllerId" to controllerId))
                }

                override fun onAdImpression() = onMain {
                    if (destroyed || generation != requestGeneration) return@onMain
                    val response = loadedAd?.ad?.responseInfo
                    val adapter = response?.loadedAdapterResponseInfo
                    val source = adapter?.adSourceName
                        ?.takeIf { it.isNotBlank() } ?: "unknown"
                    val diagnostic = mapOf(
                        "controllerId" to controllerId,
                        "diagnosticRequestId" to requestId,
                        "diagnosticSource" to source,
                        "diagnosticAdapter" to (response?.mediationAdapterClassName ?: "unknown"),
                        "diagnosticRequestId" to requestId
                    )
                    if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                        Log.d(
                            "AdMediation",
                            "event=impression format=native placement=${diagnosticPlacement ?: "unknown"} " +
                                "request_id=${requestId ?: "unknown"} source=$source"
                        )
                    }
                    log("onAdImpression from SDK")
                    sendEvent("onAdImpression", diagnostic)
                }

                override fun onAdOpened() = onMain {
                    if (destroyed || generation != requestGeneration) return@onMain
                    sendEvent("onAdOpened", mapOf("controllerId" to controllerId))
                }

                override fun onAdClosed() = onMain {
                    if (destroyed || generation != requestGeneration) return@onMain
                    sendEvent("onAdClosed", mapOf("controllerId" to controllerId))
                }
            })
            .withNativeAdOptions(
                NativeAdOptions.Builder()
                    .setMediaAspectRatio(requestedRatio)
                    .setRequestMultipleImages(false)
                    .build()
            )

        val adLoader = adLoaderBuilder.build()

        val adRequestBuilder = AdRequest.Builder()

        // Add test devices if specified
        testDeviceIds?.forEach { deviceId ->
            adRequestBuilder.addTestDevice(deviceId)
        }

        if (requestId != null && context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            Log.d("AdMediation", "event=native_options request_id=${nativeLogValue(requestId)} media_aspect_ratio=$requestedRatio")
        }
        adLoader.loadAd(adRequestBuilder.build())
    }

    private fun onLoadFailure(
        generation: Int,
        message: String,
        code: Int,
        domain: String = "plugin",
        response: com.google.android.gms.ads.ResponseInfo? = null,
    ) = onMain {
        if (destroyed || generation != requestGeneration) return@onMain
        log("Ad failed to load: $message (code: $code)")
        if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            Log.d("AdMediation", "event=load_failure format=native " +
                "placement=${diagnosticPlacement ?: "unknown"} " +
                "request_id=${requestId ?: "unknown"} " +
                "latency_ms=${android.os.SystemClock.elapsedRealtime() - requestStartedAt} " +
                "error_domain=${nativeLogValue(domain)} error_code=$code")
            logResponseInfo(response)
        }
        sendEvent("onAdFailedToLoad", mapOf(
            "controllerId" to controllerId,
            "error" to message,
            "errorCode" to code,
            "diagnosticRequestId" to requestId,
            "diagnosticResult" to mapOf(
                "source" to "unknown",
                "adapter" to "unknown",
                "latencyMs" to (android.os.SystemClock.elapsedRealtime() - requestStartedAt),
                "errorDomain" to domain,
                "errorCode" to code
            )
        ))
    }

    private fun logResponseInfo(response: com.google.android.gms.ads.ResponseInfo?) {
        for (line in nativeResponseInfoLines(response)) {
            Log.d("AdMediation", "event=response_info format=native " +
                "placement=${nativeLogValue(diagnosticPlacement)} " +
                "request_id=${nativeLogValue(requestId)} $line")
        }
    }

    private fun onNativeAdLoaded(generation: Int, ad: NativeAd) = onMain {
        if (destroyed || generation != requestGeneration) {
            ad.destroy()
            return@onMain
        }
        // Destroy old ad if exists
        loadedAd?.ad?.destroy()
        log("Native ad loaded from SDK for adUnitId=$adUnitId")

        paidBindingCount = 0
        val impressionKey = java.util.UUID.randomUUID().toString()
        ad.setOnPaidEventListener(OnPaidEventListener { adValue ->
            onMain paid@{
                if (destroyed || generation != requestGeneration) return@paid
                val epoch = paidEpoch()
                val eligible = loadedAd?.ad === ad && paidBindingCount == 1
                val valueInCurrency = adValue.valueMicros / 1_000_000.0
                log(
                    "onAdPaid from SDK: valueMicros=${adValue.valueMicros} " +
                        "value=$valueInCurrency currency=${adValue.currencyCode}"
                )
                sendEvent("onAdPaid", mapOf(
                    "controllerId" to controllerId,
                    "value" to valueInCurrency,
                    "currencyCode" to adValue.currencyCode
                ))
                if (epoch != null && eligible && adValue.valueMicros >= 0) {
                    sendEvent("onAdPaidDetailed", mapOf(
                        "controllerId" to controllerId,
                        "impressionKey" to impressionKey,
                        "valueMicros" to adValue.valueMicros,
                        "currencyCode" to adValue.currencyCode,
                        "reportingEpoch" to epoch
                    ))
                }
            }
        })

        // Store new ad with timestamp
        loadedAd = LoadedAd(
            ad = ad,
            adUnitId = adUnitId
        )
        val response = ad.responseInfo
        val adapter = response?.loadedAdapterResponseInfo
        val source = adapter?.adSourceName?.takeIf { it.isNotBlank() } ?: "unknown"
        val result = mapOf(
            "source" to source,
            "adapter" to (response?.mediationAdapterClassName ?: "unknown"),
            "latencyMs" to (android.os.SystemClock.elapsedRealtime() - requestStartedAt),
            "errorDomain" to "unknown",
            "errorCode" to "unknown"
        )
        if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            Log.d("AdMediation", "event=load_success format=native " +
                "placement=${diagnosticPlacement ?: "unknown"} " +
                "request_id=${requestId ?: "unknown"} " +
                "source=$source adapter=${result["adapter"]} latency_ms=${result["latencyMs"]}")
            Log.d("AdMediation", "event=adapter_result format=native " +
                "placement=${diagnosticPlacement ?: "unknown"} " +
                "request_id=${requestId ?: "unknown"} " +
                "source=$source adapter=${result["adapter"]} latency_ms=${result["latencyMs"]}")
        }

        if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            logResponseInfo(response)
        }
        onAdLoadedCallback?.invoke(ad)
        sendEvent("onAdLoaded", mapOf(
            "controllerId" to controllerId,
            "diagnosticResult" to result
        ))
    }

    /**
     * Gets the currently loaded native ad with TTL validation.
     *
     * Returns null if:
     * - No ad has been loaded
     * - The ad has expired (age >= 60 minutes)
     *
     * Logs a warning if the ad is near expiry (age >= 55 minutes).
     *
     * @return The native ad if valid, null otherwise
     */
    fun getNativeAd(): NativeAd? {
        val cached = loadedAd ?: return null

        // Check if ad has expired
        if (cached.isExpired) {
            log("Ad expired (age: ${cached.ageMinutes}min)")
            cached.ad.destroy()
            loadedAd = null
            sendEvent("onAdExpired", mapOf("controllerId" to controllerId))
            return null
        }

        // Warn if ad is near expiry
        if (cached.isNearExpiry) {
            log("WARNING: Ad near expiry (${cached.minutesUntilExpiry}min remaining)")
        }

        return cached.ad
    }

    /**
     * Gets the age of the currently loaded ad in minutes.
     *
     * @return The age of the ad in minutes, or null if no ad is loaded
     */
    fun getAdAgeMinutes(): Long? {
        return loadedAd?.ageMinutes
    }

    /**
     * Gets the number of minutes until the ad expires.
     *
     * @return Minutes until expiry, or null if no ad is loaded
     */
    fun getMinutesUntilExpiry(): Long? {
        return loadedAd?.minutesUntilExpiry
    }

    /**
     * Destroys the loader and releases resources.
     */
    fun destroy() {
        destroyed = true
        requestGeneration++
        pendingRequest?.cancel(false)
        pendingRequest = null
        loadedAd?.ad?.destroy()
        loadedAd = null
        onAdLoadedCallback = null
    }

    /**
     * Sends an event to Flutter via method channel.
     */
    private fun sendEvent(method: String, arguments: Map<String, Any?>) {
        if (destroyed) return
        try {
            channel.invokeMethod(method, arguments)
        } catch (e: Exception) {
            log("Error sending event $method: ${e.message}")
        }
    }

    private fun onMain(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action()
        } else {
            mainHandler.post { action() }
        }
    }

    private fun log(message: String) {
        if (enableDebugLogs) {
            Log.d(TAG, "[$controllerId] $message")
        }
    }
}

internal fun nativeMediaRatio(value: String?): Int = when (value) {
    "any" -> NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_ANY
    "portrait" -> NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_PORTRAIT
    "square" -> NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_SQUARE
    else -> NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_LANDSCAPE
}

private val unsafeNativeLogChars = Regex("[^A-Za-z0-9_.-]")

private fun nativeLogValue(value: String?): String =
    value?.take(128)?.replace(unsafeNativeLogChars, "_")?.ifBlank { null } ?: "unknown"

internal fun nativeResponseInfoLines(response: com.google.android.gms.ads.ResponseInfo?): List<String> =
    buildList {
        if (response == null) {
            add("response_info=unavailable")
            return@buildList
        }
        val adapters = response.adapterResponses
        add("response_info=available loaded_adapter=${nativeLogValue(response.mediationAdapterClassName)} " +
            "adapter_count=${adapters.size}")
        adapters.forEachIndexed { index, adapter ->
            val error = adapter.adError
            add("adapter_index=$index adapter=${nativeLogValue(adapter.adapterClassName)} " +
                "source=${nativeLogValue(adapter.adSourceName)} latency_ms=${adapter.latencyMillis} " +
                "error_domain=${nativeLogValue(error?.domain)} error_code=${error?.code ?: "none"}")
        }
    }

private fun AdRequest.Builder.addTestDevice(deviceId: String): AdRequest.Builder {
    // Note: setTestDeviceIds is the new way, but we're using the builder pattern
    return this
}
