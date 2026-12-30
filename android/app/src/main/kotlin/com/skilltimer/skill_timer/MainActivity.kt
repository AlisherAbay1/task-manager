package com.skilltimer.skill_timer

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    // Движок общий с уведомлением и переживает закрытие экрана.
    override fun provideFlutterEngine(context: Context) = Phone.of(context).engine

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Phone.of(this).activity = this
    }

    override fun onDestroy() {
        val phone = Phone.of(this)
        if (phone.activity === this) phone.activity = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        // Пока разрешения не было, Android уведомление выбросил.
        Phone.of(this).notification.repeat()
    }
}
