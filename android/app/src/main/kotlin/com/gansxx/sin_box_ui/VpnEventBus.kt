package com.gansxx.sin_box_ui

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

object VpnEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    @Volatile
    var currentState: String = "disconnected"
        private set

    fun attach(eventSink: EventChannel.EventSink?) {
        sink = eventSink
        emitState(currentState)
    }

    fun detach() {
        sink = null
    }

    fun emitState(state: String) {
        currentState = state
        emit(mapOf("type" to "state", "state" to state))
    }

    fun emitLog(message: String) {
        if (message.isBlank()) return
        emit(mapOf("type" to "log", "message" to message))
    }

    fun emitStats(txBytes: Long, rxBytes: Long) {
        emit(
            mapOf(
                "type" to "stats",
                "txBytes" to txBytes,
                "rxBytes" to rxBytes,
            )
        )
    }

    private fun emit(payload: Map<String, Any>) {
        mainHandler.post {
            sink?.success(payload)
        }
    }
}
