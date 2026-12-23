# Mini Sayans — versão Godot (GDScript)

Port paralelo da versão HTML (https://jfcbxp.github.io/mini-sayans/), com as
mesmas mecânicas, números e visual aprovados. A versão HTML continua viva;
esta é a versão de app (Android).

## Como jogar
- **Jogar sozinho**: você + 3 bots.
- **Criar sala (Coop online)**: gera um código de 5 letras; passe pro amigo.
- **Entrar na sala**: digite o código do amigo. Até 4 jogadores; o host pode
  completar as vagas com bots. Quem cria a sala é o host (autoritativo).
- Controles: joystick (empurrar forte = correr; empurrar 2x rápido voando =
  voo rápido), SOCO (toque rápido encadeia; segurar carrega; na LUTA INTENSA
  segure pra injetar Ki), PODER (segurar carrega, soltar dispara; no choque
  de poderes segure pra empurrar), CARREGAR KI (até 125%), TRANSFORMAR
  (toque sobe de forma; segurar volta à base), DEFESA (segurar), VOAR.
  Teclado: WASD/setas, J soco, K poder, L ki, T transformar, H defesa, F voar.

## Coop online (sem servidor pago)
- Transporte principal: **WebRTC P2P** (plugin oficial webrtc-native) com
  sinalização pela nuvem pública do PeerJS (`wss://0.peerjs.com`, prefixo
  `mini-sayans-godot-v1-`, separado das salas do HTML).
- **Fallback automático**: se o canal WebRTC não abrir em ~6s (NAT fechado),
  o jogo usa relay MQTT público (broker EMQX, `wss://broker.emqx.io:8084/mqtt`).
  O host escuta nos dois ao mesmo tempo; o primeiro que conectar vence.
- Sincroniza: nome/cor/cabelo, movimento/voo, soco, feixe, choque de
  poderes, defesa/repelida, Ki, transformações, morte/respawn na forma base,
  destruição do cenário, boneco de treino, evento do planeta/fim de jogo.
- Limites honestos: broker público não tem garantia de serviço e os tópicos
  são públicos (quem souber o código entra); convidado não tem predição
  local, então a latência aparece no personagem dele.

## Build
- Godot 4.4.1, GDScript. Export Android debug: `build/MiniSayans.apk`
  (pacote `com.jfc.minisayans`, minSdk 21, targetSdk 34).
- Arquiteturas: **arm64-v8a + x86_64** (o webrtc-native não publica lib
  armeabi-v7a; celulares 32-bit antigos não instalam esta versão).
- APK de teste (debug, assinado com chave de debug) — não é o da Play Store.

## Estrutura
- `scripts/main.gd` — jogo, UI, HUD, desenho; `scripts/fighter.gd` — lutador;
  `scripts/data.gd` — formas/números; `scripts/sound.gd` — sons sintetizados;
  `scripts/net.gd` — Coop (WebRTC/PeerJS + fallback MQTT).
- `assets/tiles/` — tilesheets (corpo/cabelo/aura/poder/cenário em camadas
  separadas; transformar muda só cabelo + aura).
- Testes: `godot --headless -- --autotest`, `--planettest`, `--shot=<menu|lobby|hud|beam|clash|intense|water|explosao1|explosao2|explosao3|cabelos>`,
  `--coop-host` / `--coop-join` (com `--sig=`/`--mqtt=` p/ servidores locais).

## Knockback/queda e repelida (v1.2, 2026-12-22)
Quem leva soco carregado (carga >= 0,32) ou feixe sem defender é DERRUBADO:
sai voando em arco com sprite de queda girando, arrasta pelo chão destruindo
o rastro (poeira, sulco queimado, splash no lago), cai abrindo cratera e fica
caído sem controle até levantar — igual ao HTML. Feixe arrasta a vítima
continuamente e arremessa no fim se a carga era alta (>= 0,66). Soco rápido
dá knockback curto com breve perda de controle. Medido no `--kbtest`:
soco máximo entre iguais ~1.146px (base), ~1.876px (SSJ1), ~3.251px (Blue).
Defesa que repele: segurar DEFESA com poder total transformado >= 2,25x o do
atacante repele o feixe (bola com cauda que explode longe); entre iguais só
segura gastando Ki. Teste: treine no boneco até liberar o Blue (8.000),
transforme, fique de frente pra um bot fraco, espere ele carregar/soltar o
poder e segure DEFESA antes do feixe chegar.

## Morte do planeta e cabelos (v1.4, 2026-12-22)
A 2ª destruição agora replica a sequência do HTML: 60s de destruição lenta
com explosões animadas cada vez maiores/frequentes pelo mapa (pedaços do
chão voando, fumaça, anel), rachaduras de lava se espalhando (também no
minimapa), lava subindo, cinzas/brasas caindo, raios vermelhos, tremores e
estrondos crescendo, céu escurecendo com brilho vermelho (cenário preto
atrás), avisos por fase, contador no topo e contagem 5..1 — todo mundo
vivo lutando/fugindo (respawn normal durante os 60s). No fim, explosão
total escalonada, todo mundo morre sem respawn, fundo de espaço estrelado
e tela de fim de jogo após o espetáculo. No Coop o host sincroniza
relógio/eventos/fim e o convidado roda tremor/cinzas localmente.
Cabelos refeitos fiéis ao HTML: base da cabeça, mechas de cada estilo,
topo liso recortado (Liso/Rabo/Raspado), rabo de cavalo atrás, juba
SSJ3/SSJ4 com escala por estilo e rotação voando/caído, rosto Ultra Ego.
Medido no `--planettest`: 5 explosões aos 10s, 23 aos 35s, 56 aos 58s
(60 no total), 67 rachaduras, todos mortos sem respawn, painel de fim.

## Cabelo único SSJ3/SSJ4 (v1.5, 2026-12-22)
Feedback do João: dava pra ver um cabelo atrás do cabelo normal no
SSJ3/SSJ4. Causa: a juba longa era desenhada atrás do corpo E o cabelo
normal/espetado por cima (mais a cúpula da cor do cabelo). Agora a juba
é o único cabelo nessas formas: sem cabelo normal, sem mechas do estilo
e cúpula de pele (testa fina). Como a arte da juba é de costas (o arco
abre na altura do tronco), ela é gerada em runtime com o topo comprimido
(`_make_warp_mane`), então o arco abre na testa e a mesma juba é
desenhada atrás e na frente do corpo (mechas sobre os ombros), sem
cobrir o rosto e sem duplicar.

## Juba SSJ3/SSJ4 de perfil (v1.6, 2026-12-22)
- De lado (voando/correndo/soco/poder/defesa de perfil) a juba longa fica
  só atrás da cabeça/corpo, recuada e mais estreita, fluindo pra trás
  como no HTML; o topo da cabeça é o cabelo normal de perfil. A cópia da
  juba na frente do corpo (v1.5) só vale de frente/costas/caído — de
  perfil ela cobria rosto e tronco.

## Loading próprio, balanceamento, 1ª transformação épica e água (v1.7, 2026-12-22)
- Abertura nossa: boot splash do Mini Sayans (`splash.png`, gerada dos
  tilesheets aprovados) + tela de loading interna com barra animada
  enquanto texturas/mundo/UI carregam em etapas. Sem logo do Godot.
- Balanceamento soco x poder revalidado: dano normalizado pelo HP da
  forma do atacante. Entre iguais em qualquer forma: soco rápido 5,5%
  do HP, soco carregado máximo 21%, feixe máximo 15,5%/s (4s = 62%,
  nunca mata igual de 1 hit). Antes o soco carregado chegava a 27,4%
  no Ultra Ego e o feixe rendia menos na exposição real.
- Primeira transformação de cada forma vira evento épico (~4,4-6,2s):
  céu escurecendo, nuvens girando, raios ao redor, chão rachando,
  pedras levitando, ondas de aura, grito longo sintetizado, tremor
  crescente, flash e nome gigante no pico (cabelo muda no pico),
  zoom leve de câmera. Repetições ~1,15s. Sincroniza no Coop.
- Água reagindo de verdade: corrigido bug em que a abertura era
  desenhada na origem do mundo (só a espuma aparecia). Feixe sobre o
  lago (mesmo voando), voo baixo/rápido, aura, choque, explosão e
  bola repelida abrem valeta com espuma e spray, voltando em ~3-5s.
- Limites do mapa cercados por cordilheira de montanhas (pedregulhos
  grandes do scenery em duas fileiras). Arremessado muito forte contra
  o limite (>950px/s de impacto), o lutador bate no pedregulho:
  rachaduras, poeira, BOOMMM, dano extra proporcional (4-14% do HP,
  sem matar quem estava cheio) e fica caído no buraco da pedra.
  Animação dramática (zoom + BOOMMM gigante) só na tela da vítima
  local; os outros veem o impacto no mundo. Sincroniza no Coop.
  Impacto fraco só bate e para. Verificado no `--boomtest`.

## Cinemática do pedregulho + mira do poder mais pesada (v1.8, 2026-12-22)
- O impacto no pedregulho virou CINEMÁTICA anime só na tela do player
  arremessado (~3,2s): letterbox de cinema, HUD some, personagem dele
  grande voando de costas girando em câmera lenta com linhas de
  velocidade e montanhas passando, pedregulho gigante aproximando,
  freeze frame no impacto, rachaduras se espalhando, pedaços voando,
  "BOOMMM!" gigante, legenda e ele caído no buraco da pedra; fade de
  volta ao jogo. Durante a cinemática ele fica sem controle e
  invulnerável. Os outros jogadores só veem o impacto no mundo; bot
  não tem cinemática. No Coop, se a vítima é o convidado, a
  cinemática roda na tela dele (host sincroniza pelo evento).
  Verificado no `--boomtest` (forte dispara e volta ao jogo; fraco não).
- Mira do poder disparado mais lenta/pesada (feedback do João): a
  velocidade angular máxima caiu de 0,58→0,22 rad/s (HTML) para
  0,50→0,19 com mais inércia, poeira nos pés e tremida ao forçar a
  mira; mirar carregando também pesa mais. Medido no `--beamtest`:
  feixe fraco gira 20,0 graus no 1o segundo segurando perpendicular
  (HTML ~24) e feixe máximo Blue 6,4 graus (HTML ~8).
- Rastro do poder no chão estilo anime: sulco profundo escavado
  seguindo o feixe (segmentos permanentes, sincronizados no Coop),
  bordas levantadas de terra/pedra quebrada, interior escuro com
  brasa/lava esfriando por ~16s e fumaça subindo, poeira e pedaços
  voando enquanto o feixe passa. Largura proporcional à espessura do
  poder: feixe fino = risco estreito; máximo Blue+ = vala larga.

## Performance da água (v1.9, 2026-12-22)
Feedback do João: efeito na água bom, mas com lag ao soltar poder no
lago. Causa: cada abertura eram ~25 desenhos/frame e o feixe criava
dezenas de aberturas sobrepostas por segundo (mais spray sem teto e
o sulco do rastro com ~70 desenhos por segmento). Correção sem mudar
o visual: abertura da água, anel de ondulação e sulco viraram stamps
pré-renderizados (1 desenho cada), aberturas sobrepostas fundem,
tetos de partículas menores e eventos de água do Coop limitados a
~11/s. Medido no --watertest (renderizador por software): feixe
contínuo no lago 259,9ms/2.158 draw calls -> 146,8ms/869 draw calls
(parado na margem: ~90ms/458, custo base do software renderer).

## Loading em etapas, rastro sob a água e varredura de cabelos (v2.0, 2026-12-22)
- **Abertura**: cena boot leve (`scenes/boot.tscn`/`scripts/boot.gd`) mostra
  nossa tela de loading logo após o splash e carrega a cena principal em
  segundo plano (`load_threaded_request`); a barra continua na cena
  principal enquanto texturas/mundo/UI carregam em etapas. Variantes de
  cúpula de cabelo, juba com arco levantado e stamps de água/ondulação/
  sulco viraram assets pré-gerados em `assets/tiles/` (antes eram gerados
  pixel a pixel em GDScript na abertura, segurando o splash).
- **Rastro sob a água**: decals de destruição (sulco do feixe, crateras,
  queimados) desenham no chão, ANTES dos lagos — trecho dentro do lago
  fica submerso, com abertura/espuma da água por cima.
- **Varredura de cabelos**: grade das 12 formas (frente/lado voando/
  costas), poses de ação SSJ3/SSJ4/Ultra Ego e 9 estilos conferidos em
  screenshot. Correções: juba SSJ3/SSJ4 sem cópia da frente nos frames de
  queda/caído (cobria rosto/corpo, inclusive na cinemática), juba menor e
  ancorada na cabeça nesses frames, rotação da juba/rabo espelhada com
  flip, aura deitada pra trás no voo de lado e girando junto na queda,
  aura/cabelo da cinemática ancorados no eixo do corpo com o tremor.


## Nota sobre esta branch (`godot-version`)

Esta branch guarda o código-fonte da versão Godot/GDScript do Mini Sayans (a versão HTML publicada fica na branch `main`). Os arquivos de código, cenas, scripts e `.import` estão todos aqui.

Os **assets binários** (tilesheets `assets/tiles/*.webp`, `icon.png`, `splash.png` e as bibliotecas do addon `addons/webrtc_native/lib/*.so`/`*.dll`) **não foram incluídos nesta branch** porque a ferramenta de publicação usada só aceita arquivos de texto. O projeto completo, com todos os assets, está no zip `mini-sayans-godot.zip` entregue ao João. As bibliotecas do WebRTC são do plugin oficial **webrtc-native 1.2.2** (Godot), baixável nas releases do projeto godotengine/webrtc-native no GitHub; coloque-as em `addons/webrtc_native/lib/`.
