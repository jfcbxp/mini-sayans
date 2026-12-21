# Mini Sayans — Game Design v1

Jogo 2D top-down multiplayer para navegador, com evolução futura para Android.
Inspirado no DU (Dragon Universe / BYOND), com nomes e arte próprios.

## Escopo da v1
- Um único mapa top-down.
- Uma única raça jogável: os Sayans (inspirados nos Saiyajins).
- Multiplayer: o jogador escolhe um nome e entra direto no jogo, sem cadastro.

## Mecânicas principais
### Duas camadas de altura
- Personagem pode estar no chão (andando) ou voando.
- Quem está voando só atinge quem está voando.
- Quem está andando só atinge quem está andando.
- Sombra no chão e escala do sprite indicam a altura.

### Progressão por dano sofrido
- A cada dano sofrido, o poder (BP) do personagem aumenta gradualmente.
- É a fantasia central da raça: apanhar e voltar mais forte.
- Precisa de trava anti-farm (retorno decrescente / teto por período) para
  dois jogadores não farmarem poder infinitamente um no outro.

### Transformações automáticas por nível de poder
1. Forma base.
2. Ao atingir um nível de poder: forma inspirada no Kaioken
   (aura vermelha, multiplicador de poder, drena stamina/HP).
3. Ao atingir um nível maior: forma inspirada no SSJ
   (cabelo dourado, aura dourada, multiplicador maior).
- Desbloqueio automático ao cruzar o limiar de poder.

Atualização 2026-12-20 (feedback do João após testar a v1):
- Mais transformações, em sequência: SSJ1, SSJ2, SSJ3, God e Blue
  (inspiradas), além da Fúria/Kaioken.
- Cada forma muda a camada do cabelo (cor e/ou forma) e a aura:
  SSJ1 dourado, SSJ2 dourado mais espetado com raios, SSJ3 cabelo
  dourado longo, God cabelo e aura vermelhos, Blue cabelo e aura azuis.
- A transformação precisa dar a sensação real de ficar mais forte contra
  quem está na forma base: multiplicadores crescentes de dano, poder do
  feixe, velocidade e resistência.
- Os sprites da v1 ficaram infantis e diferentes do combinado; refazer
  mirando na imagem de conceito aprovada (guerreiro anime detalhado,
  sério, pequeno no mapa amplo).
- A disputa/choque de poderes não estava acontecendo; corrigir a
  detecção e garantir que aconteça entre jogador e bots e entre jogadores.

### Poder único da v1: onda de energia
- Inspirado no Kamehameha: carregar e disparar um feixe de energia.
- Choque de poderes: se dois feixes se encontrarem de frente, entra em
  disputa; vence quem tiver mais poder (BP + energia investida),
  empurrando o ponto de choque até atingir o perdedor.

## Arte
- Evolução dos sprites 16x16 do BYOND: personagens maiores (32x32 ou 48x48),
  top-down, 4 direções, animação de andar e de voar.
- Sombra projetada para leitura da altura.

### Sprites em camadas (objetos separados)
O personagem NÃO é um sprite único. São camadas independentes, desenhadas
uma sobre a outra, cada uma com suas próprias animações sincronizadas:
1. **Corpo** (pele/base do personagem)
2. **Cabelo** (objeto separado)
3. **Roupas/armadura** (objeto separado)
4. **Aura** (objeto/efeito separado, ligado e desligado)
5. Cauda, se aplicável, também como camada própria.

Regras de transformação:
- Ao virar a forma inspirada no SSJ, **só o cabelo muda** (forma e/ou cor
  da camada de cabelo) e a aura dourada liga. Corpo e roupas não mudam.
- Na forma inspirada no Kaioken, a aura vermelha liga sobre o personagem.
- Isso permite personalização: trocar cabelo, roupa e cores de forma
  independente, como nos jogos do BYOND.

## Controles / botões de ação
Botões na tela (celular) e teclas equivalentes (teclado):
- **Soco** — ataque corpo a corpo. Só acerta quem está na mesma altura.
- **Poder** — dispara a onda de energia (com choque de poderes).
  Segurar carrega: o feixe começa fino e engrossa com a carga, com dano,
  empurrão e força no choque proporcionais. Visual igual à referência:
  núcleo branco brilhante, glow colorido, anéis de energia fluindo ao
  longo do feixe, partículas/fragmentos, explosão de luz no choque.
  O jogador escolhe a cor do seu poder na tela inicial.
- **Carregar Ki** — segurar para recuperar a barra de Ki.
- **Aumentar Ki (Power Up)** — elevar o poder atual; é o que empurra o
  personagem até o limiar da próxima transformação.
- **Transformar** — entra/sai da forma desbloqueada (Fúria, Ascensão Dourada).
- **Voar** — alterna entre chão e voo (muda a camada de altura).
- Movimento: joystick virtual no celular, WASD/setas no teclado.

## Referência visual (prints do DU enviados pelo João em 2026-12-20)
Versão moderna daqueles prints, mantendo a leitura de gameplay:
- Mapa top-down amplo, personagem pequeno em relação ao mundo.
- Campo de grama detalhado, árvores altas, árvore grande, formações rochosas,
  lago na borda, crateras de impacto no chão.
- Feixes de energia longos atravessando a tela, com anéis de energia e
  ponto de choque brilhante no meio (beam clash).
- Nome acima da cabeça, balão de chat, barras de HP/Ki no canto superior,
  hotbar de habilidades embaixo, caixa de chat.
- Modernização: pixel art em alta resolução com sombreamento suave,
  sombras macias, partículas e brilho nos efeitos, HUD limpa.

## Plataformas
- Agora: navegador (teclado + controles touch).
- Depois: Android, a partir do mesmo projeto (Godot + GDScript).

## Atualização 2026-12-20 (drama)
- Animação de carregar/aumentar Ki: pose gritando, aura subindo, pedras levitando.
- Disputa de poderes longa e dramática (6-12s); outros podem entrar ajudando
  o lado de onde dispararam; segurar Aumentar Ki empurra gastando Ki —
  se o Ki acabar, perde.
- Cabeça do feixe é uma bola de energia visível viajando: dá para ver
  chegando e reagir.
- Transformações com sequência dramática: grito, raios, flash, nome da
  forma na tela.
- Luta intensa aleatória: os dois se teleportam pelo mapa trocando golpes;
  o mais fraco é jogado no chão e cria cratera.
