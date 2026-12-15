package com.rats.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // High-importance channel so rat alerts pop up on screen with sound.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "rat_alerts",
                "تنبيهات رصد الجرذان",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply { description = "إشعار عند رصد جرذ في إحدى الكاميرات" }
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
