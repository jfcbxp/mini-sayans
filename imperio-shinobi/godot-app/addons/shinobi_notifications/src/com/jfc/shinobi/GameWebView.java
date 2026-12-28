package com.jfc.shinobi;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.pm.ActivityInfo;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.HashSet;
import java.util.Set;

/**
 * Rota híbrida (paridade total): o app mostra o PRÓPRIO cliente web do
 * Império Shinobi em WebView tela cheia, retrato. Tudo que tem no web
 * tem no app, igual — aldeia pintada, mapa, relatórios com preview de
 * batalha, clã, mercado, Hokage. A camada nativa cuida das
 * notificações locais: a cada 20 s um JS lê o estado do jogo na página
 * (filas, marchas, incoming) e entrega os eventos futuros para a ponte,
 * que agenda no AlarmManager (sobrevive app fechado/reboot).
 */
final class GameWebView {
    private static WebView webView;
    private static final Handler handler = new Handler(Looper.getMainLooper());
    private static final Set<Integer> scheduledIds = new HashSet<>();

    // Extrai eventos futuros do estado global do cliente web.
    // ids estáveis por tipo+chave; at_ms no relógio do aparelho
    // (end/arrive estão no relógio do servidor; serverOffset corrige).
    private static final String EXTRACT_JS =
        "(function(){try{"
        + "if(typeof state==='undefined'||!state||!state.villages)return '';"
        + "var off=(typeof serverOffset==='number')?serverOffset:0;"
        + "var ev=[];"
        + "var BN={main:'Torre do Hokage',barracks:'Quartel Shinobi',wood:'Bosque',clay:'Poço de Argila',iron:'Mina de Ferro',farm:'Fazenda',warehouse:'Armazém',wall:'Muralha',market:'Mercado',hideout:'Esconderijo',hospital:'Hospital Shinobi',academia:'Academia Ninja',monument:'Monumento do Hokage'};"
        + "state.villages.forEach(function(v){var d=v.data||{};"
        + "(d.buildQ||[]).forEach(function(q,i){ev.push({id:100000+v.id*100+i,"
        + "title:'🏯 Construção concluída',"
        + "body:(BN[q.b]||q.b)+' ficou pronto em '+v.name+'.',at:q.end-off});});"
        + "(d.trainQ||[]).forEach(function(q,i){var end=q.next+Math.max(0,(q.left-1))*(q.per||0)*1000;"
        + "ev.push({id:200000+v.id*100+i,title:'🥋 Treino concluído',"
        + "body:'As tropas terminaram o treino em '+v.name+'.',at:end-off});});"
        + "});"
        + "(state.marches||[]).forEach(function(m){"
        + "var t=m.kind==='attack'?'⚔️ Suas tropas chegaram ao alvo'"
        + ":m.kind==='support'?'🛡️ Apoio chegou':m.kind==='wounded'?'✚ Feridos chegaram ao hospital'"
        + ":m.kind==='spy'?'🕵️ ANBU chegou':'↩️ Tropas voltaram';"
        + "ev.push({id:300000+m.id,title:t,"
        + "body:(m.from_name||'')+' → '+(m.to_name||'')+' ('+m.to_x+'|'+m.to_y+').',"
        + "at:m.arrive_ms-off});});"
        + "(state.incoming||[]).forEach(function(m){"
        + "var atk=m.kind==='attack';"
        + "ev.push({id:400000+m.id,"
        + "title:atk?'🚨 Ataque chegando!':'🛡️ Apoio a caminho chegou',"
        + "body:(m.from_owner||'Jogador')+' — '+(m.from_name||'')+' → '+(m.to_name||'')+'.',"
        + "at:m.arrive_ms-off});});"
        + "return JSON.stringify(ev);}catch(e){return '';}})()";

    public static class Bridge {
        private final Context ctx;
        Bridge(Context ctx) { this.ctx = ctx; }

        @JavascriptInterface
        public String getFcmToken() {
            Fcm.init(ctx);
            return Fcm.token(ctx);
        }

        @JavascriptInterface
        public void scheduleEvents(String json) {
            if (json == null || json.isEmpty()) return;
            try {
                JSONArray ev = new JSONArray(json);
                Set<Integer> now = new HashSet<>();
                long nowMs = System.currentTimeMillis();
                for (int i = 0; i < ev.length(); i++) {
                    JSONObject e = ev.optJSONObject(i);
                    if (e == null) continue;
                    int id = e.optInt("id");
                    long at = e.optLong("at");
                    now.add(id);
                    if (at > nowMs) {
                        AlarmStore.schedule(ctx, id, e.optString("title"),
                                e.optString("body"), at);
                    }
                }
                for (Integer old : new HashSet<>(scheduledIds)) {
                    if (!now.contains(old)) AlarmStore.cancel(ctx, old);
                }
                scheduledIds.clear();
                scheduledIds.addAll(now);
            } catch (Exception ignored) {}
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    static void open(final Activity activity, final String url) {
        activity.runOnUiThread(() -> {
            activity.setRequestedOrientation(
                    ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
            if (webView != null) return;
            webView = new WebView(activity);
            webView.setBackgroundColor(Color.rgb(43, 26, 12));
            WebSettings s = webView.getSettings();
            s.setJavaScriptEnabled(true);
            s.setDomStorageEnabled(true);
            s.setDatabaseEnabled(true);
            s.setLoadWithOverviewMode(true);
            s.setUseWideViewPort(true);
            s.setSupportZoom(false);
            s.setMediaPlaybackRequiresUserGesture(false);
            webView.addJavascriptInterface(
                    new Bridge(activity.getApplicationContext()),
                    "ShinobiNative");
            webView.setWebChromeClient(new WebChromeClient());
            webView.setWebViewClient(new WebViewClient() {
                @Override
                public void onPageFinished(WebView view, String u) {
                    poll(view);
                }
            });
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT);
            activity.addContentView(webView, lp);
            webView.loadUrl(url);
            handler.postDelayed(new Runnable() {
                @Override public void run() {
                    if (webView != null) {
                        poll(webView);
                        handler.postDelayed(this, 20000);
                    }
                }
            }, 20000);
        });
    }

    private static final String REGISTER_JS =
        "(function(){try{"
        + "var t=ShinobiNative.getFcmToken();"
        + "if(!t||typeof rpc!=='function'||typeof session==='undefined'||!session)return;"
        + "if(window.__shinobiPushToken===t)return;"
        + "window.__shinobiPushToken=t;"
        + "rpc('register_push_token',{p_token:t,p_platform:'android'})"
        + ".catch(function(){window.__shinobiPushToken=null;});"
        + "}catch(e){}})()";

    private static void poll(WebView view) {
        view.evaluateJavascript(
            "(function(){var r=" + EXTRACT_JS
            + ";if(r)ShinobiNative.scheduleEvents(r);})()", null);
        view.evaluateJavascript(REGISTER_JS, null);
    }

    /** Botão voltar: navega no histórico da página antes de sair. */
    static boolean onBackPressed() {
        if (webView != null && webView.canGoBack()) {
            webView.goBack();
            return true;
        }
        return false;
    }
}
