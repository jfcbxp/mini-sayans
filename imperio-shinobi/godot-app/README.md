# Império Shinobi — app Android (Godot 4.4)

Cliente Android do mesmo mundo do jogo web
(https://jfcbxp.github.io/mini-sayans/imperio-shinobi/). Mesma conta
(Supabase Auth e-mail/senha), mesmos RPCs (`get_state`, `map_around`,
`build`, `train`, cancelamentos...). O servidor decide tudo; o app só
exibe e envia comandos. Nada do jogo web foi alterado.

APK pronto (debug, instalável): `~/workspace/your_files/imperio-shinobi/ImperioShinobi.apk`
(package `com.jfc.imperioshinobi`, versão 0.1, ~174 MB porque leva
arm64 + x86_64; assinatura debug v2 verificada com apksigner).

## O que o app faz (v0.1)

- **Login real** no Supabase (mesmos endpoints do cliente web), sessão
  guardada no aparelho (`user://session.json`, como o localStorage do
  web; senha nunca é guardada), refresh automático quando o token expira.
- **Criar conta com convite** e tela de fundar aldeia para conta
  autenticada ainda fora do mundo; "esqueci minha senha" igual ao web.
- **Aldeia**: recursos, população, filas de construção/treino com
  contagem regressiva e cancelamento, prédios com nível e botão
  Construir/Melhorar, tropas em casa e recrutamento rápido de Genin.
  (Promoções com elemento, mercado, clã, fórum, Hokage, atacar pelo mapa
  etc. continuam no jogo web por ora — o servidor valida custo/requisito
  e o erro dele aparece na tela.)
- **Mapa** básico 15×11 (`map_around`): sua aldeia, clã, abandonadas e
  outros jogadores, navegação por setas, toque para detalhes.
- **Marchas**: incoming (ataque/apoio) e marchas próprias com contagem,
  cancelar marcha.
- **Relatórios** recentes.
- Atualiza sozinho a cada 30 s com o app aberto e no botão Atualizar.
  Multi-aldeia: seletor no topo quando há mais de uma.

## Notificações — o que funciona hoje e o que falta

### Funciona: notificações locais agendadas (sem custo, sem conta nova)

Toda vez que o app busca o estado, ele agenda no Android
(AlarmManager, plugin próprio em `addons/shinobi_notifications/`) um
aviso para cada evento futuro **já conhecido**:

- conclusão de construção (`buildQ[].end`);
- conclusão de treino (`trainQ`: `next + (left-1) × per`);
- chegada das suas tropas (ataque/apoio/retorno, `marches[].arrive_ms`);
- chegada de ataque/apoio **incoming já visível** (`incoming[].arrive_ms`).

Os alarmes disparam com o app fechado, sobrevivem a reboot
(BootReceiver reagenda) e são reagendados a cada atualização (cancelados
se a fila/marcha sumir). Na primeira entrada o app pede a permissão de
notificações do Android 13+; sem ela o Android não mostra os avisos.
No Android 12+, alarme exato pode exigir liberar "Alarmes e lembretes"
para o app nas Configurações; sem isso o aviso cai numa janela de
~10 minutos em volta do horário.

### Falta: push real para ataque lançado com o app fechado

Se um ataque for lançado **depois** da última abertura do app, não há
como agendar localmente — o aparelho simplesmente não sabe. Isso exige
push de verdade (FCM, Firebase Cloud Messaging), igual ao Tribal Wars.
**Não foi criada nenhuma conta Firebase.** O que falta, exatamente:

1. **Projeto Firebase gratuito do João** (console.firebase.google.com,
   plano Spark, sem cartão): criar projeto, registrar app Android com
   package `com.jfc.imperioshinobi`, baixar o `google-services.json`.
2. **No app**: colocar o `google-services.json` no build, adicionar a
   dependência `com.google.firebase:firebase-messaging` (via export
   plugin), compilar o `ShinobiMessagingService` (esqueleto pronto em
   `fcm/ShinobiMessagingService.java.txt`) e fazer `getFcmToken()` do
   plugin devolver o token real. A interface GDScript já está pronta:
   `Notif.fcm_token()` + `Api.register_push_token(token)` são chamados a
   cada atualização e hoje falham em silêncio porque não há token/RPC.
3. **No Supabase**: aplicar `fcm/push_migration.sql` (tabela
   `private.push_tokens` + RPC `register_push_token`, pronta e **não
   aplicada**) e publicar a Edge Function emissora
   (`fcm/edge-function/index.ts`, esqueleto pronto, **não publicada**)
   com os segredos do Firebase; disparar a partir de trigger em
   `private.marches` quando `kind='attack'` contra aldeia de outro
   jogador (pg_net ou fila + cron). A `service_role` fica só no
   servidor, nunca no APK.

Conclusão de construção/treino e chegada das próprias tropas **não**
precisam de FCM — já estão cobertas pelas notificações locais acima.

## Como gerar o APK de novo

Pré-requisitos nesta VM: Godot 4.4.1 + templates, JDK 17 e Android SDK
em `~/workspace/tools` (`env.sh`). O template de build Gradle já está
instalado em `android/build/` (gerado, ~200 MB; pode apagar e reinstalar
pelo editor em Project → Install Android Build Template — nesse caso
reaplicar: `android/.gdignore`, `android/.build_version` com
`4.4.1.stable`, e nesta VM o `distributionUrl` do wrapper apontando para
o zip local do Gradle em `~/workspace/tools/downloads/`).

```bash
./build_apk.sh          # export debug -> build/ImperioShinobi.apk
```

O script trata as particularidades de rede desta VM (proxy + CA própria
+ IPv4 no Java); fora dela é só o export normal. Build Gradle é
obrigatório: sem ele o Godot não mescla o plugin de notificações
(código + manifest) no APK.

Recompilar o plugin (só se mexer no Java):
`addons/shinobi_notifications/build_aar.sh`.

## Teste visual sem servidor

Dados fictícios, nenhuma chamada ao servidor, sessão intocada:

```bash
godot --path . -- --demo=login     # ou village | map | marches
godot --path . -- --demo=village --shot=/tmp/foto.png   # salva e sai
```

## O que foi testado / o que não foi

Testado: projeto abre e renderiza as 4 telas (screenshots em
`~/workspace/your_files/imperio-shinobi/app-screenshot-*.png`, modo
demo); lógica de eventos de notificação com estado fictício (4 eventos,
horários conferidos); endpoint de login do Supabase responde no formato
esperado (credencial falsa → `invalid_credentials`; **nenhuma conta real
foi usada**); APK assinado (apksigner v2 OK), package/versão/permissões
conferidos com aapt, plugin + receivers presentes no manifest e no dex.

Não testado (precisa do celular do João): instalar e abrir o APK,
login com a conta dele, notificações disparando de verdade com o app
fechado, comportamento em Android 13+ (permissão) e 12+ (alarme exato).

## v0.2 — rota híbrida (paridade total, fonte única)

A v0.1 nativa foi rejeitada (horizontal, sem aldeia pintada, mapa
diferente, sem preview de batalha). A v0.2 é híbrida: o app abre o
próprio cliente web publicado em WebView retrato tela cheia
(`GameWebView.java`) — tudo que tem no web tem no app, igual, e
atualiza junto ao publicar o web, sem recompilar nem duplicar lógica.
Camada nativa: retrato forçado, voltar Android, sessão persistente,
ícone/splash e notificações locais agendadas via ponte JS
(`ShinobiNative.scheduleEvents`, lê filas/marchas/incoming do estado
da página a cada 20 s → AlarmManager). Telas nativas Godot ficam só
como demo desktop. Auditoria completa:
`~/workspace/your_files/imperio-shinobi/paridade-app/AUDITORIA-PARIDADE.md`.

## v0.3 — push FCM plugado no app (servidor pendente de passos do João)

Projeto Firebase `imperio-shinobi` (Spark, grátis, sem cartão) criado
pelo João; `google-services.json` no projeto. App: serviço
`ShinobiMessagingService`, token registrado no Supabase via ponte JS
(`register_push_token`). Servidor: migração 030 (tokens/fila/trigger
sino→fila, no GitHub) + Edge Function `push-fcm` pronta. Passos que
faltam (backup→aplicar 030, chave service account só do João como
secret no Supabase, publicar função, cron de dreno, teste no celular)
em `fcm/README.md`. APK auditado: serviço + MESSAGING_EVENT no
manifesto, FirebaseMessaging no dex, package/retrato mantidos.
