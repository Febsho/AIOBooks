package me.febsho.aiobooks.feature.library

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock

internal class SleepShake(context: Context, private val extend: () -> Unit) : SensorEventListener, AutoCloseable {
    private val manager = context.getSystemService(SensorManager::class.java)
    private var lastShake = 0L

    init {
        manager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let {
            manager.registerListener(this, it, SensorManager.SENSOR_DELAY_UI)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    override fun onSensorChanged(event: SensorEvent) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastShake >= 1800 && event.values.sumOf { (it * it).toDouble() } > 24 * 24) {
            lastShake = now
            extend()
        }
    }

    override fun close() { manager?.unregisterListener(this) }
}
