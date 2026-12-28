package com.jfc.shinobi;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Alarmes do AlarmManager somem no reboot: reagenda os guardados. */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            AlarmStore.rescheduleAll(context);
        }
    }
}
