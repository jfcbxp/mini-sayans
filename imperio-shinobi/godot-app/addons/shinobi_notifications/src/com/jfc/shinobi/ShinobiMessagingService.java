package com.jfc.shinobi;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

import java.util.Map;

/** Recebe push FCM (ataque incoming, mensagem, relatório, conquista)
 *  mesmo com o app fechado e posta a notificação. */
public class ShinobiMessagingService extends FirebaseMessagingService {
    @Override
    public void onMessageReceived(RemoteMessage message) {
        String title = null, body = null;
        if (message.getNotification() != null) {
            title = message.getNotification().getTitle();
            body = message.getNotification().getBody();
        }
        Map<String, String> data = message.getData();
        if (title == null) title = data.get("title");
        if (body == null) body = data.get("body");
        if (title == null) title = "Império Shinobi";
        if (body == null) body = "";
        int id = 900000 + (int) (System.currentTimeMillis() % 90000);
        AlarmReceiver.show(this, id, title, body);
    }

    @Override
    public void onNewToken(String token) {
        Fcm.saveToken(this, token);
    }
}
