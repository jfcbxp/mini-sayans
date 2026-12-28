package com.jfc.shinobi;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

/** Dispara quando um alarme agendado vence: posta a notificação. */
public class AlarmReceiver extends BroadcastReceiver {
    static final String CHANNEL_ID = "imperio_shinobi";

    @Override
    public void onReceive(Context context, Intent intent) {
        int id = intent.getIntExtra(AlarmStore.EXTRA_ID, 0);
        String title = intent.getStringExtra(AlarmStore.EXTRA_TITLE);
        String body = intent.getStringExtra(AlarmStore.EXTRA_BODY);
        if (title == null) title = "Império Shinobi";
        if (body == null) body = "";
        show(context, id, title, body);
        AlarmStore.forget(context, id);
    }

    static void show(Context context, int id, String title, String body) {
        NotificationManager nm = (NotificationManager)
                context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel channel = new NotificationChannel(
                    CHANNEL_ID, "Império Shinobi",
                    NotificationManager.IMPORTANCE_HIGH);
            channel.setDescription(
                    "Conclusão de construção/treino, chegada de tropas e ataques");
            nm.createNotificationChannel(channel);
        }
        Intent open = context.getPackageManager()
                .getLaunchIntentForPackage(context.getPackageName());
        PendingIntent contentIntent = null;
        if (open != null) {
            open.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                    | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
            contentIntent = PendingIntent.getActivity(context, id, open, flags);
        }
        Notification.Builder builder = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(context, CHANNEL_ID)
                : new Notification.Builder(context);
        builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true);
        if (contentIntent != null) builder.setContentIntent(contentIntent);
        try {
            nm.notify(id, builder.build());
        } catch (SecurityException ignored) {
            // Sem POST_NOTIFICATIONS o Android ignora; nada a fazer aqui.
        }
    }
}
