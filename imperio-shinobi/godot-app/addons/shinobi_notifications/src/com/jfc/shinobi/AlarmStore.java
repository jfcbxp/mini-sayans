package com.jfc.shinobi;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Guarda os alarmes agendados (SharedPreferences) e agenda/cancela no
 * AlarmManager. Sobrevive ao app fechado; o BootReceiver reagenda após
 * reboot a partir desta lista.
 */
final class AlarmStore {
    static final String PREFS = "shinobi_notifications";
    static final String KEY_ALARMS = "alarms_json";
    static final String EXTRA_ID = "id";
    static final String EXTRA_TITLE = "title";
    static final String EXTRA_BODY = "body";

    private AlarmStore() {}

    static synchronized void schedule(Context ctx, int id, String title,
                                      String body, long atMillis) {
        JSONArray alarms = load(ctx);
        JSONArray kept = new JSONArray();
        for (int i = 0; i < alarms.length(); i++) {
            JSONObject a = alarms.optJSONObject(i);
            if (a != null && a.optInt("id") != id) kept.put(a);
        }
        try {
            JSONObject a = new JSONObject();
            a.put("id", id);
            a.put("title", title);
            a.put("body", body);
            a.put("at", atMillis);
            kept.put(a);
        } catch (JSONException ignored) {}
        save(ctx, kept);
        arm(ctx, id, title, body, atMillis);
    }

    static synchronized void cancel(Context ctx, int id) {
        JSONArray alarms = load(ctx);
        JSONArray kept = new JSONArray();
        for (int i = 0; i < alarms.length(); i++) {
            JSONObject a = alarms.optJSONObject(i);
            if (a != null && a.optInt("id") != id) kept.put(a);
        }
        save(ctx, kept);
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        if (am != null) am.cancel(pendingIntent(ctx, id, "", ""));
    }

    static synchronized void cancelAll(Context ctx) {
        JSONArray alarms = load(ctx);
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        for (int i = 0; i < alarms.length(); i++) {
            JSONObject a = alarms.optJSONObject(i);
            if (a != null && am != null) {
                am.cancel(pendingIntent(ctx, a.optInt("id"), "", ""));
            }
        }
        save(ctx, new JSONArray());
    }

    /** Reagenda tudo que ainda está no futuro (após reboot). */
    static synchronized void rescheduleAll(Context ctx) {
        long now = System.currentTimeMillis();
        JSONArray alarms = load(ctx);
        JSONArray kept = new JSONArray();
        for (int i = 0; i < alarms.length(); i++) {
            JSONObject a = alarms.optJSONObject(i);
            if (a == null) continue;
            long at = a.optLong("at");
            if (at > now) {
                kept.put(a);
                arm(ctx, a.optInt("id"), a.optString("title"),
                        a.optString("body"), at);
            }
        }
        save(ctx, kept);
    }

    static synchronized void forget(Context ctx, int id) {
        JSONArray alarms = load(ctx);
        JSONArray kept = new JSONArray();
        for (int i = 0; i < alarms.length(); i++) {
            JSONObject a = alarms.optJSONObject(i);
            if (a != null && a.optInt("id") != id) kept.put(a);
        }
        save(ctx, kept);
    }

    private static void arm(Context ctx, int id, String title, String body,
                            long atMillis) {
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        PendingIntent pi = pendingIntent(ctx, id, title, body);
        boolean exact = Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms();
        try {
            if (exact) {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pi);
            } else {
                // Sem permissão de alarme exato (Android 12+): janela de
                // ~10 min. O usuário pode liberar em Configurações >
                // Apps > Império Shinobi > Alarmes e lembretes.
                am.setWindow(AlarmManager.RTC_WAKEUP, atMillis, 10 * 60 * 1000L, pi);
            }
        } catch (SecurityException e) {
            am.setWindow(AlarmManager.RTC_WAKEUP, atMillis, 10 * 60 * 1000L, pi);
        }
    }

    private static PendingIntent pendingIntent(Context ctx, int id,
                                               String title, String body) {
        Intent intent = new Intent(ctx, AlarmReceiver.class);
        intent.putExtra(EXTRA_ID, id);
        intent.putExtra(EXTRA_TITLE, title);
        intent.putExtra(EXTRA_BODY, body);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= 23) flags |= PendingIntent.FLAG_IMMUTABLE;
        return PendingIntent.getBroadcast(ctx, id, intent, flags);
    }

    private static JSONArray load(Context ctx) {
        SharedPreferences prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String raw = prefs.getString(KEY_ALARMS, "[]");
        try {
            return new JSONArray(raw);
        } catch (JSONException e) {
            return new JSONArray();
        }
    }

    private static void save(Context ctx, JSONArray alarms) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY_ALARMS, alarms.toString()).apply();
    }
}
