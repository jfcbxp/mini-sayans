#!/usr/bin/env bash
# Restaura os binários exatos (PNG/AAR) a partir dos .b64 versionados.
# O conector GitHub usado só aceita UTF-8; base64 preserva os bytes.
set -euo pipefail
cd "$(dirname "$0")"
find binaries-b64 -name '*.b64' -print0 | while IFS= read -r -d '' f; do
  rel="${f#binaries-b64/}"; rel="${rel%.b64}"
  mkdir -p "$(dirname "$rel")"
  base64 -d "$f" > "$rel"
  echo "restaurado: $rel"
done
