package com.rfivesix.trainlibre.system

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.time.LocalDate

/**
 * Real-time system broadcast bridge that monitors system date changes at midnight.
 * Listens for ACTION_DATE_CHANGED, ACTION_TIME_TICK (for midnight crossover),
 * ACTION_TIME_CHANGED, and ACTION_TIMEZONE_CHANGED.
 */
class DateChangeBridge(private val context: Context, binaryMessenger: BinaryMessenger) {

    companion object {
        const val CHANNEL_NAME = "trainlibre.system/date_change"
        private const val TAG = "DateChangeBridge"
    }

    private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var lastRecordedDate: LocalDate = LocalDate.now()
    private var isRegistered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            val currentDate = LocalDate.now()

            val isDateChanged = when (action) {
                Intent.ACTION_DATE_CHANGED -> true
                Intent.ACTION_TIMEZONE_CHANGED -> true
                Intent.ACTION_TIME_CHANGED -> !currentDate.isEqual(lastRecordedDate)
                Intent.ACTION_TIME_TICK -> !currentDate.isEqual(lastRecordedDate)
                else -> false
            }

            if (isDateChanged) {
                Log.d(TAG, "System date changed detected ($action): $lastRecordedDate -> $currentDate")
                lastRecordedDate = currentDate
                mainHandler.post {
                    channel.invokeMethod("onDateChanged", mapOf(
                        "action" to action,
                        "timestamp" to System.currentTimeMillis(),
                        "date" to currentDate.toString()
                    ))
                }
            }
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getCurrentDate" -> {
                    result.success(LocalDate.now().toString())
                }
                else -> result.notImplemented()
            }
        }
        register()
    }

    fun register() {
        if (isRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_DATE_CHANGED)
            addAction(Intent.ACTION_TIME_TICK)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ContextCompat.registerReceiver(
                    context,
                    receiver,
                    filter,
                    ContextCompat.RECEIVER_NOT_EXPORTED
                )
            } else {
                context.registerReceiver(receiver, filter)
            }
            isRegistered = true
            Log.d(TAG, "Registered system broadcast receiver for date change events")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to register date change receiver", e)
        }
    }

    fun unregister() {
        if (!isRegistered) return
        try {
            context.unregisterReceiver(receiver)
        } catch (e: Exception) {
            Log.e(TAG, "Error unregistering receiver", e)
        }
        isRegistered = false
    }
}
