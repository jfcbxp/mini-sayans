# Push FCM — estado e passos restantes (tudo grátis, plano Spark)

Projeto Firebase do João: `imperio-shinobi`, app Android
`com.jfc.imperioshinobi`, `google-services.json` recebido em
2026-12-27. Plano Spark = grátis, sem cartão; FCM não cobra por
mensagem. Nada aqui exige Blaze/cartão.

## Já feito

- **App**: `ShinobiMessagingService` recebe push e posta notificação;
  `Fcm.init` inicializa Firebase com as opções do google-services.json
  (manual, sem plugin Gradle); token guardado no aparelho e registrado
  no Supabase pela ponte JS (`register_push_token` com a sessão do
  jogo, a cada abertura/poll de 20 s). Dependência
  `firebase-messaging:24.1.0` via export plugin. Notificações locais
  (construção/treino/chegadas) continuam como estavam.
- **Migração 030** (`202612270030_push_fcm.sql`, no GitHub em
  `imperio-shinobi/sql/`): `push_tokens`, `push_queue`, trigger
  sino→fila (attack_incoming, message, report, battle_win/loss,
  conquest, clan_invite, support — só se o jogador tiver token),
  RPCs `register/unregister_push_token` (authenticated) e
  `push_claim/push_done` (só service_role).
- **Edge Function** `servidor/supabase/functions/push-fcm/index.ts`:
  drena a fila, OAuth2 RS256 com a service account, envia FCM HTTP v1
  prioridade alta, apaga token morto (UNREGISTERED).

## Falta (ordem exata)

1. **Backup do mundo** (regra da casa) e aplicar a migração 030 no
   SQL Editor do Supabase. Verificar:
   `select count(*) from private.push_tokens;`
2. **João gera a chave da service account** (só ele, no console):
   Firebase → ⚙️ Configurações do projeto → Contas de serviço →
   **Gerar nova chave privada** → baixa um JSON. Esse arquivo é
   SEGREDO: não vai pro GitHub, não vai no chat público, não vai no
   APK. Ele cola o conteúdo direto no Supabase (passo 3) — ninguém
   mais precisa ver.
3. **Publicar a Edge Function** no Supabase (Edge Functions →
   Deploy new function → nome `push-fcm`, colar o `index.ts`) e
   criar a secret `FCM_SERVICE_ACCOUNT_JSON` com o conteúdo do JSON
   do passo 2 (Edge Functions → Secrets).
4. **Agendar o dreno** (SQL Editor, 1 vez; troca `<SERVICE_ROLE>`
   pela service_role do projeto — Supabase → Settings → API; ela
   também é segredo, fica só no Vault):
   ```sql
   create extension if not exists pg_cron;
   create extension if not exists pg_net;
   select vault.create_secret('<SERVICE_ROLE>', 'push_service_role');
   select cron.schedule('push-fcm-drain', '* * * * *', $$
     select net.http_post(
       url := 'https://fbzobfajundbmebxzdwg.supabase.co/functions/v1/push-fcm',
       headers := jsonb_build_object(
         'Authorization', 'Bearer ' ||
           (select decrypted_secret from vault.decrypted_secrets
             where name = 'push_service_role'),
         'Content-Type', 'application/json'),
       body := '{}'::jsonb);
   $$);
   ```
   Latência máxima do push: ~1 minuto (cron). Aceitável p/ ataque
   que leva horas; se quiser instantâneo depois, trigger com pg_net
   direto — mesma função.
5. **Testar**: instalar APK novo, abrir e logar (registra token —
   conferir `push_tokens`), fechar o app, disparar notificação de
   teste (ex.: mensagem de outra conta ou insert manual em
   `private.notifications` kind='message') e ver o push chegar.
   Só o celular do João confirma.

## Custos

Firebase Spark: FCM ilimitado grátis, sem cartão. Supabase free:
Edge Function + pg_cron dentro da cota. Nenhum passo pede cartão;
se alguma tela pedir upgrade/Blaze, parar — não é necessário.
