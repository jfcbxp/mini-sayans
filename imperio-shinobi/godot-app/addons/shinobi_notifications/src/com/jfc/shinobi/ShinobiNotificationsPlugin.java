package com.jfc.shinobi;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.os.Build;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Plugin Godot (singleton "ShinobiNotifications"): notificações locais
 * agendadas via AlarmManager. Chamado de scripts/notifications.gd.
 *
 * getFcmToken() é o ponto de encaixe do push real: hoje retorna "" porque
 * não há projeto Firebase/google-services.json. Quando houver, a
 * implementação troca para FirebaseMessaging.getInstance().getToken()
 * (ver fcm/ no projeto) sem mudar a interface GDScript.
 */
public class ShinobiNotificationsPlugin extends GodotPlugin {

    public ShinobiNotificationsPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "ShinobiNotifications";
    }

    private Context ctx() {
        Activity activity = getActivity();
        return activity != null ? activity.getApplicationContext() : null;
    }

    @UsedByGodot
    public void schedule(int id, String title, String body, long atMillis) {
        Context c = ctx();
        if (c != null && atMillis > System.currentTimeMillis()) {
            AlarmStore.schedule(c, id, title, body, atMillis);
        }
    }

    @UsedByGodot
    public void cancel(int id) {
        Context c = ctx();
        if (c != null) AlarmStore.cancel(c, id);
    }

    @UsedByGodot
    public void cancelAll() {
        Context c = ctx();
        if (c != null) AlarmStore.cancelAll(c);
    }

    @UsedByGodot
    public void showNow(int id, String title, String body) {
        Context c = ctx();
        if (c != null) AlarmReceiver.show(c, id, title, body);
    }

    @UsedByGodot
    public boolean areNotificationsEnabled() {
        Context c = ctx();
        if (c == null) return false;
        NotificationManager nm = (NotificationManager)
                c.getSystemService(Context.NOTIFICATION_SERVICE);
        return nm != null && nm.areNotificationsEnabled();
    }

    @UsedByGodot
    public boolean canScheduleExactAlarms() {
        Context c = ctx();
        if (c == null || Build.VERSION.SDK_INT < 31) return true;
        android.app.AlarmManager am = (android.app.AlarmManager)
                c.getSystemService(Context.ALARM_SERVICE);
        return am != null && am.canScheduleExactAlarms();
    }

    /** Abre o cliente web do jogo em WebView retrato tela cheia
     *  (paridade total com o web) + ponte de notificações. */
    @UsedByGodot
    public void openGame(String url) {
        Activity activity = getActivity();
        if (activity != null) GameWebView.open(activity, url);
    }

    @Override
    public boolean onMainBackPressed() {
        return GameWebView.onBackPressed();
    }

    /** Token FCM do aparelho (push real, plano Spark). */
    @UsedByGodot
    public String getFcmToken() {
        Context c = ctx();
        if (c == null) return "";
        Fcm.init(c);
        return Fcm.token(c);
    }
}
