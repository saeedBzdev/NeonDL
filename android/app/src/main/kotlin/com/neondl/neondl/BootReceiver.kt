package com.neondl.neondl

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Starting the process is enough: NeonApp boots the Flutter engine, which resumes saved downloads. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        (context.applicationContext as? NeonApp)?.ensureEngine()
    }
}
