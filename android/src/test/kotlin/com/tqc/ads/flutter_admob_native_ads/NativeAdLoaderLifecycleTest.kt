package com.tqc.ads.flutter_admob_native_ads

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.android.gms.ads.AdLoader
import com.google.android.gms.ads.nativead.NativeAd
import com.tqc.ads.flutter_admob_native_ads.ad_loader.NativeAdLoader
import io.flutter.plugin.common.BinaryMessenger
import kotlin.test.Test
import kotlin.test.assertNull
import org.mockito.Mockito

internal class NativeAdLoaderLifecycleTest {
    @Test
    fun lateSuccessAfterDestroyDestroysReturnedAd() {
        Mockito.mockStatic(Looper::class.java).use { _ ->
            Mockito.mockConstruction(Handler::class.java).use { _ ->
                var callback: NativeAd.OnNativeAdLoadedListener? = null
                Mockito.mockConstruction(AdLoader.Builder::class.java) { builder, _ ->
                    Mockito.`when`(builder.forNativeAd(Mockito.any())).thenAnswer {
                        callback = it.getArgument(0)
                        builder
                    }
                    Mockito.`when`(builder.withAdListener(Mockito.any())).thenReturn(builder)
                    Mockito.`when`(builder.withNativeAdOptions(Mockito.any())).thenReturn(builder)
                    Mockito.`when`(builder.build()).thenReturn(Mockito.mock(AdLoader::class.java))
                }.use { _ ->
                    val loader = NativeAdLoader(
                        Mockito.mock(Context::class.java), "test", "controller",
                        Mockito.mock(BinaryMessenger::class.java)
                    )
                    loader.loadAd()
                    loader.destroy()
                    val lateAd = Mockito.mock(NativeAd::class.java)
                    callback!!.onNativeAdLoaded(lateAd)
                    Mockito.verify(lateAd).destroy()
                    assertNull(loader.getNativeAd())
                }
            }
        }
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
