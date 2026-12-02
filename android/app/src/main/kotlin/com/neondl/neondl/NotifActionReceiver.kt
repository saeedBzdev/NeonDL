package com.neondl.neondl

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Pause / Resume / Cancel / Retry buttons on download notifications -> Dart. */
class NotifActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Notifs.ACTION) return
        val act = intent.getStringExtra("act") ?: return
        val id = intent.getStringExtra("id") ?: return
        val app = context.applicationContext as? NeonApp ?: return
        app.ensureEngine()
        app.sendNotifAction(act, id)
    }
}
