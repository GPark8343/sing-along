package com.singalong.sing_along

import com.singalong.sing_along.bridge.JapaneseReadingHandler
import com.singalong.sing_along.bridge.NotificationChannelHandler
import com.singalong.sing_along.bridge.PlaybackPositionStreamHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NotificationChannelHandler.CHANNEL_NAME
        ).setMethodCallHandler(NotificationChannelHandler(this))

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sing_along/playback_position"
        ).setStreamHandler(PlaybackPositionStreamHandler())

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            JapaneseReadingHandler.CHANNEL_NAME
        ).setMethodCallHandler(JapaneseReadingHandler())
    }
}
