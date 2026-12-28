package com.jfc.shinobi;

import android.content.Context;
import android.content.SharedPreferences;

import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;
import com.google.firebase.messaging.FirebaseMessaging;

/** Push real (FCM, plano Spark gratuito): inicializa o Firebase com as
 *  opções do google-services.json (manual, sem plugin Gradle) e guarda
 *  o token do aparelho. O token é registrado no Supabase pela ponte JS
 *  (GameWebView) via RPC register_push_token, usando a sessão do jogo. */
final class Fcm {
    static final String KEY_TOKEN = "fcm_token";
    private Fcm() {}

    static synchronized void init(Context ctx) {
        try {
            if (FirebaseApp.getApps(ctx).isEmpty()) {
                FirebaseOptions opts = new FirebaseOptions.Builder()
                        .setApiKey(FcmConfig.API_KEY)
                        .setApplicationId(FcmConfig.APP_ID)
                        .setProjectId(FcmConfig.PROJECT_ID)
                        .setGcmSenderId(FcmConfig.SENDER_ID)
                        .setStorageBucket(FcmConfig.STORAGE_BUCKET)
                        .build();
                FirebaseApp.initializeApp(ctx, opts);
            }
            FirebaseMessaging.getInstance().getToken()
                    .addOnCompleteListener(task -> {
                        if (task.isSuccessful() && task.getResult() != null) {
                            saveToken(ctx, task.getResult());
                        }
                    });
        } catch (Exception ignored) {
            // Sem Play Services/FCM: app segue com notificações locais.
        }
    }

    static void saveToken(Context ctx, String token) {
        ctx.getSharedPreferences(AlarmStore.PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY_TOKEN, token).apply();
    }

    static String token(Context ctx) {
        SharedPreferences p = ctx.getSharedPreferences(
                AlarmStore.PREFS, Context.MODE_PRIVATE);
        return p.getString(KEY_TOKEN, "");
    }
}
