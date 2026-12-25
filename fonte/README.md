# Mini Guerreiros — código-fonte

- `index.html` — código do jogo (HTML/CSS/JS, canvas, PeerJS para multiplayer).
  Ele carrega as tilesheets de `assets/tiles/` (body, hair, hair-long,
  scenery, power, aura — arquivos .webp).
- `GAME_DESIGN.md` — documento de design.

As tilesheets em si estão embutidas (base64) no `index.html` da raiz do
repositório, que é a versão publicada em arquivo único pelo GitHub Pages —
de lá dá para extrair cada tilesheet. Para rodar o fonte local, coloque as
tilesheets em `fonte/assets/tiles/` e sirva a pasta com qualquer servidor
estático (ex.: `python3 -m http.server`).
