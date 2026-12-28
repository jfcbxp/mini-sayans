# Branch imperio-shinobi-godot

App Godot atual do Império Shinobi (projeto em `imperio-shinobi/godot-app/`).
A branch `godot-version` é do Mini Sayans/Guerreiros e não foi alterada.

Binários (assets PNG, icon.png, ShinobiNotifications.aar) estão em
`binaries-b64/` como base64 porque o conector GitHub só aceita UTF-8.
Para restaurar os bytes exatos: `./restore_binaries.sh`
(sha256 de cada um em `binaries-b64/MANIFEST.json`).

Gerados não versionados: `.godot/`, `android/` (template/build Gradle),
`build/` e APK — regeneráveis com `build_apk.sh`.
