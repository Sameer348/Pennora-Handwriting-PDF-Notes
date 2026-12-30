package com.pennora.pennora

import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat

/** Shown while a recording runs. Without it Android mutes the microphone once the app is left. */
class RecordingService : Service() {
    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        NotificationManagerCompat.from(this).createNotificationChannel(
            NotificationChannelCompat.Builder("recording", NotificationManagerCompat.IMPORTANCE_LOW).setName("Recording").build())
        val open = PendingIntent.getActivity(this, 0,
            packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE)
        val note = NotificationCompat.Builder(this, "recording")
            .setSmallIcon(R.drawable.ic_note).setContentTitle("Pennora is recording").setContentText("Tap to go back to your note")
            .setContentIntent(open).setOngoing(true).build()
        ServiceCompat.startForeground(this, 1, note,
            if (Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0)
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()
}
