package com.bansheng.companion

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.alipay.sdk.app.EnvUtils
import com.alipay.sdk.app.PayTask
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/**
 * 支付宝 APP 支付（官方 SDK payV2）。只在安卓接入，iOS 走 Apple 内购。
 *
 * orderString 由服务端签好（/pay/alipay/orders），这里只负责拉起收银台并把
 * SDK 的原始结果交回 Dart。到账以服务端查单/通知为准，resultStatus 只用于提示。
 */
object AlipayBridge {
    // payV2 是同步阻塞调用，官方要求放在非 UI 线程。
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun configure(activity: Activity, channel: MethodChannel) {
        // handler 只弱引用 Activity：没有付款进行时不延长它的生命周期。付款期间
        // SDK 本身就要持有它，payV2 返回后即释放。
        val activityRef = WeakReference(activity)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pay" -> {
                    val order = call.argument<String>("orderString")
                    if (order.isNullOrBlank()) {
                        result.error("bad_args", "orderString is required", null)
                        return@setMethodCallHandler
                    }
                    val sandbox = call.argument<Boolean>("sandbox") == true
                    val host = activityRef.get()
                    if (host == null || host.isFinishing || host.isDestroyed) {
                        result.error("no_activity", "activity is gone", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            EnvUtils.setEnv(
                                if (sandbox) EnvUtils.EnvEnum.SANDBOX else EnvUtils.EnvEnum.ONLINE,
                            )
                            val raw = PayTask(host).payV2(order, true)
                            mainHandler.post { result.success(HashMap(raw)) }
                        } catch (error: Throwable) {
                            mainHandler.post {
                                result.error("pay_failed", error.message ?: error.javaClass.simpleName, null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
