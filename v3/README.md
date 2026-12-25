# Mini Guerreiros 3D (v3)

Versão 3D do Mini Guerreiros que roda no navegador (Three.js): `index.html` +
`ninja-data-1.js` + `ninja-data-2.js` (personagem em base64, em duas partes) +
`kaykit-data.js` (cenário em base64) + `gltf-loader.js`.
As versões 2D HTML e Godot continuam vivas e separadas.

Formas (12): Base, Impulso Rubro, Aura Dourada, Fulgor Dourado, Juba Solar,
Fera Ancestral, Coração de Fogo, Maré Celeste, Maré Profunda, Reflexo Sereno,
Reflexo Prateado e Soberba Violeta.

## Créditos e licenças

- **Three.js r180** — MIT License, Copyright 2010-2025 Three.js Authors.
  Embutido no `index.html` (build core+module concatenados).
- **PeerJS** — MIT License. Embutido, usado no Coop por código de sala.
- **Referência de técnica**: grama instanciada com vento e fade de distância,
  shaders de água/céu, iluminação quente e o pipeline de pós-processamento
  (glow por mipmaps, god rays, tonemapping, saturação, vinheta e shockwave
  de tela) seguem as técnicas e valores da build aberta **Small Magic
  v2.2.1** (de blendi), publicada sob licença MIT (Copyright (c) 2026
  Patch). Nenhum asset, nome ou arte do Small Magic foi copiado.
- **Personagem (Ninja)**: Quaternius Ultimate Animated Character Pack, de
  Quaternius (https://quaternius.com/packs/ultimatedanimatedcharacter.html),
  licenciado sob [Creative Commons Zero (CC0)](http://creativecommons.org/publicdomain/zero/1.0/).
  Modelo `ninja-hair.glb` embutido em base64 em `ninja-data-1.js` +
  `ninja-data-2.js`; cabelo (material `Hair`) e roupa (`Main`/`Details`) são
  tingidos pelo jogo conforme a forma/cor escolhida, e as poses sem clip
  próprio (defesa, voo, feixe, carga de Ki, transformação) são procedurais
  sobre os clips do pack.
  `gltf-loader.js` = GLTFLoader + SkeletonUtils do three r180 (MIT).
- **Cenário (árvores, arbustos, pedras, tufos)**: KayKit Forest Nature Pack,
  de Kay Lousberg (www.kaylousberg.com), licenciado sob
  [Creative Commons Zero (CC0)](http://creativecommons.org/publicdomain/zero/1.0/).
  Modelos embutidos em base64 em `kaykit-data.js` (gerado por
  `build_kaykit_data.py`), instanciados no jogo; destruição, colisão e
  sincronização Coop são do projeto.
- Terreno, água, céu, grama de lâminas, flores e sons são gerados
  proceduralmente no código.
