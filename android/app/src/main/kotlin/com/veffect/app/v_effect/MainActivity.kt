package com.veffect.app.v_effect

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity : FlutterActivity() {
    private val NOTIFICATION_CHANNEL = "com.veffect.app/notifications"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // カスタム広告ファクトリを "customNativeAd" というIDで登録
        val factory = MyNativeAdFactory(layoutInflater)
        GoogleMobileAdsPlugin.registerNativeAdFactory(flutterEngine, "customNativeAd", factory)

        // 通知制御用 MethodChannel（チャット既読時に該当チャットのOS通知をピンポイント消去）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATION_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "clearChatNotifications" -> {
                    val chatId = call.argument<String>("chatId")
                    if (chatId != null) {
                        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                        if (notificationManager != null) {
                            val targetTag = "dm_$chatId"
                            // 標準的なFCMタグ通知のキャンセル
                            notificationManager.cancel(targetTag, 0)

                            // Android M (API 23) 以降のアクティブ通知から対象チャットの通知を全走査してキャンセル
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                try {
                                    val activeNotifs = notificationManager.activeNotifications
                                    if (activeNotifs != null) {
                                        for (active in activeNotifs) {
                                            val tag = active.tag
                                            val id = active.id
                                            if (tag == targetTag || (tag != null && tag.contains(chatId))) {
                                                notificationManager.cancel(tag, id)
                                            }
                                        }
                                    }
                                } catch (e: Exception) {
                                    // 権限やデバイス固有の例外を安全に握り潰す
                                }
                            }
                        }
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGUMENT", "chatId is required", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)

        // リソースリークを防ぐため、エンジン破棄時に登録解除
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "customNativeAd")
    }
}

