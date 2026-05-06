package com.example.sign_app

import android.graphics.BitmapFactory
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.handlandmarker.HandLandmarker
import com.google.mediapipe.framework.image.BitmapImageBuilder
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private var handLandmarker: HandLandmarker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // HandLandmarkerOptions is a nested class inside HandLandmarker — no separate import
        try {
            val options = HandLandmarker.HandLandmarkerOptions.builder()
                .setBaseOptions(
                    BaseOptions.builder()
                        .setModelAssetPath("hand_landmarker.task")
                        .build()
                )
                .setNumHands(1)
                .setRunningMode(RunningMode.IMAGE)
                .build()

            handLandmarker = HandLandmarker.createFromOptions(this, options)
            android.util.Log.d("MainActivity", "✅ MediaPipe HandLandmarker ready")
        } catch (e: Exception) {
            android.util.Log.e("MainActivity", "❌ MediaPipe init failed: ${e.message}")
        }

        // Flutter MethodChannel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hand_landmarks"
        ).setMethodCallHandler { call, result ->
            if (call.method == "detectLandmarks") {
                try {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    val mpImage = BitmapImageBuilder(bitmap).build()
                    val detection = handLandmarker?.detect(mpImage)
                    val landmarks = detection?.landmarks()?.firstOrNull()
                        ?.flatMap { lm -> listOf(lm.x(), lm.y(), lm.z()) }
                        ?: emptyList<Float>()
                    result.success(landmarks)
                } catch (e: Exception) {
                    android.util.Log.e("MainActivity", "Detection error: ${e.message}")
                    result.success(emptyList<Float>())
                }
            } else {
                result.notImplemented()
            }
        }
    }
}