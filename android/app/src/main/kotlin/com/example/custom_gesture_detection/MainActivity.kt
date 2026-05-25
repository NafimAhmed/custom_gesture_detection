


package com.example.custom_gesture_detection

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.handlandmarker.HandLandmarker
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max

class MainActivity : FlutterActivity() {

    private val channelName = "custom.hand.detector/channel"

    private var handLandmarker: HandLandmarker? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var lastTimestampMs = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        setupHandLandmarkerSafely()

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->

            when (call.method) {
                "detect" -> {
                    val args = call.arguments as? Map<*, *>

                    if (args == null) {
                        result.error(
                            "INVALID_ARGS",
                            "Arguments are null",
                            null
                        )
                        return@setMethodCallHandler
                    }

                    if (handLandmarker == null) {
                        result.error(
                            "MODEL_NOT_READY",
                            "HandLandmarker model is not initialized. Check android/app/src/main/assets/models/hand_landmarker.task",
                            null
                        )
                        return@setMethodCallHandler
                    }

                    executor.execute {
                        try {
                            val response = detectHand(args)

                            mainHandler.post {
                                result.success(response)
                            }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error(
                                    "DETECT_ERROR",
                                    e.message ?: "Hand detection failed",
                                    e.stackTraceToString()
                                )
                            }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun setupHandLandmarkerSafely() {
        try {
            val baseOptions = BaseOptions.builder()
                .setModelAssetPath("models/hand_landmarker.task")
                .build()

            val options = HandLandmarker.HandLandmarkerOptions.builder()
                .setBaseOptions(baseOptions)
                .setRunningMode(RunningMode.VIDEO)
                .setNumHands(1)
                .setMinHandDetectionConfidence(0.5f)
                .setMinHandPresenceConfidence(0.5f)
                .setMinTrackingConfidence(0.5f)
                .build()

            handLandmarker = HandLandmarker.createFromOptions(this, options)
        } catch (e: Exception) {
            handLandmarker = null
            e.printStackTrace()
        }
    }

    private fun detectHand(args: Map<*, *>): Map<String, Any> {
        val width = (args["width"] as Number).toInt()
        val height = (args["height"] as Number).toInt()

        val y = args["y"] as ByteArray
        val u = args["u"] as ByteArray
        val v = args["v"] as ByteArray

        val yRowStride = (args["yRowStride"] as Number).toInt()
        val uvRowStride = (args["uvRowStride"] as Number).toInt()
        val uvPixelStride = (args["uvPixelStride"] as Number).toInt()

        val rotationDegrees = (args["rotationDegrees"] as Number).toInt()

        val bitmap = yuv420ToBitmap(
            width = width,
            height = height,
            y = y,
            u = u,
            v = v,
            yRowStride = yRowStride,
            uvRowStride = uvRowStride,
            uvPixelStride = uvPixelStride
        )

        val rotatedBitmap = rotateBitmap(
            bitmap = bitmap,
            rotationDegrees = rotationDegrees
        )

        val mpImage = BitmapImageBuilder(rotatedBitmap).build()

        val now = SystemClock.uptimeMillis()
        lastTimestampMs = max(now, lastTimestampMs + 1)

        val detectionResult = handLandmarker?.detectForVideo(
            mpImage,
            lastTimestampMs
        )

        val hands = mutableListOf<Map<String, Any>>()

        val landmarksList = detectionResult?.landmarks() ?: emptyList()
        val handednessList = detectionResult?.handedness() ?: emptyList()

        for (i in landmarksList.indices) {
            val landmarkMaps = landmarksList[i].map { landmark ->
                mapOf(
                    "x" to landmark.x().toDouble(),
                    "y" to landmark.y().toDouble(),
                    "z" to landmark.z().toDouble()
                )
            }

            val category = handednessList.getOrNull(i)?.firstOrNull()

            hands.add(
                mapOf(
                    "handedness" to (category?.categoryName() ?: "Unknown"),
                    "score" to (category?.score()?.toDouble() ?: 0.0),
                    "landmarks" to landmarkMaps
                )
            )
        }

        return mapOf(
            "imageWidth" to rotatedBitmap.width,
            "imageHeight" to rotatedBitmap.height,
            "hands" to hands
        )
    }

    private fun yuv420ToBitmap(
        width: Int,
        height: Int,
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
        yRowStride: Int,
        uvRowStride: Int,
        uvPixelStride: Int
    ): Bitmap {
        val nv21 = ByteArray(width * height + width * height / 2)

        var outputOffset = 0

        for (row in 0 until height) {
            val inputOffset = row * yRowStride

            if (inputOffset + width <= y.size && outputOffset + width <= nv21.size) {
                System.arraycopy(
                    y,
                    inputOffset,
                    nv21,
                    outputOffset,
                    width
                )
            }

            outputOffset += width
        }

        val chromaHeight = height / 2
        val chromaWidth = width / 2

        for (row in 0 until chromaHeight) {
            for (col in 0 until chromaWidth) {
                val uvOffset = row * uvRowStride + col * uvPixelStride

                if (
                    uvOffset < v.size &&
                    uvOffset < u.size &&
                    outputOffset + 1 < nv21.size
                ) {
                    nv21[outputOffset++] = v[uvOffset]
                    nv21[outputOffset++] = u[uvOffset]
                }
            }
        }

        val yuvImage = YuvImage(
            nv21,
            ImageFormat.NV21,
            width,
            height,
            null
        )

        val outputStream = ByteArrayOutputStream()

        yuvImage.compressToJpeg(
            Rect(0, 0, width, height),
            80,
            outputStream
        )

        val imageBytes = outputStream.toByteArray()

        return BitmapFactory.decodeByteArray(
            imageBytes,
            0,
            imageBytes.size
        )
    }

    private fun rotateBitmap(
        bitmap: Bitmap,
        rotationDegrees: Int
    ): Bitmap {
        if (rotationDegrees == 0) return bitmap

        val matrix = Matrix()
        matrix.postRotate(rotationDegrees.toFloat())

        return Bitmap.createBitmap(
            bitmap,
            0,
            0,
            bitmap.width,
            bitmap.height,
            matrix,
            true
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        try {
            handLandmarker?.close()
            handLandmarker = null
            executor.shutdown()
        } catch (_: Exception) {
        }

        super.cleanUpFlutterEngine(flutterEngine)
    }
}