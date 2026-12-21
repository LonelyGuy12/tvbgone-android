package com.example.antvbgone

import android.content.Context
import android.hardware.ConsumerIrManager
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.tvbgone/ir"
        private const val MAX_PATTERN_DURATION_US = 2_000_000L
    }

    private var irManager: ConsumerIrManager? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val irExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        irManager = getSystemService(Context.CONSUMER_IR_SERVICE) as? ConsumerIrManager

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasIrEmitter" -> handleHasIrEmitter(result)
                    "getCarrierFrequencies" -> handleGetCarrierFrequencies(result)
                    "transmit" -> handleTransmit(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun handleHasIrEmitter(result: MethodChannel.Result) {
        try {
            val hasEmitter = irManager?.hasIrEmitter() == true
            result.success(hasEmitter)
        } catch (e: Exception) {
            result.error(
                "IR_CHECK_FAILED",
                e.localizedMessage ?: "Failed to query IR emitter availability.",
                null,
            )
        }
    }

    private fun handleGetCarrierFrequencies(result: MethodChannel.Result) {
        val manager = irManager
        if (manager == null) {
            result.success(emptyList<List<Int>>())
            return
        }
        try {
            if (!manager.hasIrEmitter()) {
                result.success(emptyList<List<Int>>())
                return
            }
            val ranges = manager.carrierFrequencies
                ?.map { range -> listOf(range.minFrequency, range.maxFrequency) }
                ?: emptyList()
            result.success(ranges)
        } catch (e: Exception) {
            result.error(
                "IR_FREQUENCIES_FAILED",
                e.localizedMessage ?: "Failed to read supported IR carrier frequencies.",
                null,
            )
        }
    }

    private fun handleTransmit(call: MethodCall, result: MethodChannel.Result) {
        val manager = irManager
        if (manager == null || !safeHasEmitter(manager)) {
            result.error(
                "NO_IR_EMITTER",
                "This device does not have a built-in IR emitter.",
                null,
            )
            return
        }

        val frequency = call.argument<Int>("frequency")
        if (frequency == null || frequency <= 0) {
            result.error(
                "INVALID_FREQUENCY",
                "Carrier frequency must be a positive integer in Hz.",
                null,
            )
            return
        }

        val pattern = extractPattern(call.argument<Any>("pattern"))
        if (pattern == null || pattern.isEmpty()) {
            result.error(
                "INVALID_PATTERN",
                "IR pattern must be a non-empty IntArray of microsecond durations.",
                null,
            )
            return
        }

        var totalDurationUs = 0L
        for (duration in pattern) {
            if (duration <= 0) {
                result.error(
                    "INVALID_PATTERN",
                    "All IR pattern pulse durations must be greater than 0 microseconds.",
                    null,
                )
                return
            }
            totalDurationUs += duration.toLong()
        }

        if (totalDurationUs > MAX_PATTERN_DURATION_US) {
            result.error(
                "PATTERN_TOO_LONG",
                "IR pattern exceeds Android's 2-second maximum transmit duration.",
                null,
            )
            return
        }

        // Run synchronous hardware transmit off the UI thread so animations stay smooth.
        irExecutor.execute {
            try {
                manager.transmit(frequency, pattern)
                mainHandler.post { result.success(true) }
            } catch (e: SecurityException) {
                mainHandler.post {
                    result.error(
                        "PERMISSION_DENIED",
                        e.localizedMessage ?: "TRANSMIT_IR permission was denied.",
                        null,
                    )
                }
            } catch (e: UnsupportedOperationException) {
                mainHandler.post {
                    result.error(
                        "UNSUPPORTED_OPERATION",
                        e.localizedMessage ?: "IR transmission is not supported on this device.",
                        null,
                    )
                }
            } catch (e: IllegalArgumentException) {
                mainHandler.post {
                    result.error(
                        "INVALID_ARGUMENT",
                        e.localizedMessage ?: "Invalid IR frequency or pulse pattern.",
                        null,
                    )
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "TRANSMIT_FAILED",
                        e.localizedMessage ?: "Failed to transmit IR signal.",
                        null,
                    )
                }
            }
        }
    }

    private fun extractPattern(rawPattern: Any?): IntArray? {
        return when (rawPattern) {
            is IntArray -> rawPattern
            is List<*> -> {
                val values = IntArray(rawPattern.size)
                for (i in rawPattern.indices) {
                    val number = rawPattern[i] as? Number ?: return null
                    values[i] = number.toInt()
                }
                values
            }
            else -> null
        }
    }

    private fun safeHasEmitter(manager: ConsumerIrManager): Boolean {
        return try {
            manager.hasIrEmitter()
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        irExecutor.shutdown()
        super.onDestroy()
    }
}
