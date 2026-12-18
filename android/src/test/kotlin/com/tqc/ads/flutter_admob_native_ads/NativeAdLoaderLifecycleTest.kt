package com.tqc.ads.flutter_admob_native_ads

import com.google.android.gms.ads.nativead.NativeAdOptions
import com.tqc.ads.flutter_admob_native_ads.ad_loader.nativeMediaRatio
import kotlin.test.assertEquals
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.android.gms.ads.AdLoader
import com.google.android.gms.ads.nativead.NativeAd
import com.tqc.ads.flutter_admob_native_ads.ad_loader.NativeAdLoader
import io.flutter.plugin.common.BinaryMessenger
import kotlin.test.Test
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import org.mockito.Mockito

internal class NativeAdLoaderLifecycleTest {
    @Test
    fun mediaRatioMapsWireNamesAndFallsBackForOlderClients() {
        assertEquals(NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_ANY, nativeMediaRatio("any"))
        assertEquals(NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_PORTRAIT, nativeMediaRatio("portrait"))
        assertEquals(NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_SQUARE, nativeMediaRatio("square"))
        for (name in listOf(null, "landscape", "invalid")) {
            assertEquals(NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_LANDSCAPE, nativeMediaRatio(name))
        }
    }

    @Test
    fun lateSuccessAfterDestroyDestroysReturnedAdOnMain() {
        Mockito.mockStatic(Looper::class.java).use { loopers ->
            val mainLooper = Mockito.mock(Looper::class.java)
            loopers.`when`<Looper> { Looper.getMainLooper() }.thenReturn(mainLooper)
            val mainTasks = LinkedBlockingQueue<Runnable>()
            Mockito.mockConstruction(Handler::class.java) { handler, _ ->
                Mockito.`when`(handler.post(Mockito.any())).thenAnswer {
                    mainTasks.add(it.getArgument(0))
                }
            }.use { _ ->
                var callback: NativeAd.OnNativeAdLoadedListener? = null
                Mockito.mockConstruction(AdLoader.Builder::class.java) { builder, _ ->
                    Mockito.`when`(builder.forNativeAd(Mockito.any())).thenAnswer {
                        callback = it.getArgument(0)
                        builder
                    }
                    Mockito.`when`(builder.withAdListener(Mockito.any())).thenReturn(builder)
                    Mockito.`when`(builder.withNativeAdOptions(Mockito.any())).thenReturn(builder)
                    Mockito.`when`(builder.build()).thenReturn(Mockito.mock(AdLoader::class.java))
                }.use { builders ->
                    val requests = mutableListOf<Runnable>()
                    val loader = NativeAdLoader(
                        { requests.add(it) }, Mockito.mock(Context::class.java), "test", "controller",
                        Mockito.mock(BinaryMessenger::class.java)
                    )
                    Mockito.mockStatic(android.os.SystemClock::class.java).use { _ ->
                        loader.loadAd()
                    }
                    assertNull(callback)
                    requests.single().run()
                    kotlin.test.assertEquals(1, builders.constructed().size)
                    loader.destroy()
                    val lateAd = Mockito.mock(NativeAd::class.java)
                    callback!!.onNativeAdLoaded(lateAd)
                    Mockito.verify(lateAd, Mockito.never()).destroy()
                    assertNotNull(mainTasks.poll(5, TimeUnit.SECONDS)).run()
                    Mockito.verify(lateAd).destroy()
                    assertNull(loader.getNativeAd())
                }
            }
        }
    }

    @Test
    fun responseInfoLogsAdapterOutcomeWithoutRawErrorMessage() {
        val response = Mockito.mock(com.google.android.gms.ads.ResponseInfo::class.java)
        val adapter = Mockito.mock(com.google.android.gms.ads.AdapterResponseInfo::class.java)
        val error = com.google.android.gms.ads.AdError(3, "private payload", "com.google.android.gms.ads")
        Mockito.`when`(response.adapterResponses).thenReturn(listOf(adapter))
        Mockito.`when`(adapter.adapterClassName).thenReturn("example.Adapter")
        Mockito.`when`(adapter.adSourceName).thenReturn("Example Network")
        Mockito.`when`(adapter.latencyMillis).thenReturn(42L)
        Mockito.`when`(adapter.adError).thenReturn(error)

        val line = com.tqc.ads.flutter_admob_native_ads.ad_loader.nativeResponseInfoLines(response).last()
        kotlin.test.assertContains(line, "adapter=example.Adapter")
        kotlin.test.assertContains(line, "source=Example_Network")
        kotlin.test.assertContains(line, "latency_ms=42")
        kotlin.test.assertContains(line, "error_domain=com.google.android.gms.ads error_code=3")
        kotlin.test.assertFalse(line.contains("private payload"))
    }

    @Test
    fun expiredAdIsDestroyedAndRemoved() {
        Mockito.mockStatic(Looper::class.java).use { _ ->
            Mockito.mockConstruction(Handler::class.java).use { _ ->
                val loader = NativeAdLoader(
                    Mockito.mock(Context::class.java), "test", "controller",
                    Mockito.mock(BinaryMessenger::class.java)
                )
                val ad = Mockito.mock(NativeAd::class.java)
                val field = NativeAdLoader::class.java.getDeclaredField("loadedAd")
                field.isAccessible = true
                field.set(loader, NativeAdLoader.LoadedAd(ad, 0, "test"))
                assertNull(loader.getNativeAd())
                Mockito.verify(ad).destroy()
            }
        }
    }
}
