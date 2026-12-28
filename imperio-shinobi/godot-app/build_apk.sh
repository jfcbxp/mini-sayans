#!/usr/bin/env bash
# Gera build/ImperioShinobi.apk (debug, instalável) via export Godot+Gradle.
# Na primeira vez o Gradle baixa as dependências Android (precisa de
# internet); depois usa o cache em ~/.gradle.
#
# Particularidades desta VM (inofensivas fora dela):
# - Java conecta no loopback com origem IPv6 externa e o cliente do Gradle
#   nunca alcança o daemon -> -Djava.net.preferIPv4Stack=true.
# - A rede sai por proxy com CA própria (MITM): o Gradle precisa das
#   systemProp.*.proxy* (geradas do ambiente, apagadas ao final) e de um
#   truststore com essa CA, senão o TLS das dependências falha.
# Nada de credencial é gravado no projeto.
set -euo pipefail
source "$HOME/workspace/tools/env.sh"
cd "$(dirname "$0")"

export JAVA_TOOL_OPTIONS="-Djava.net.preferIPv4Stack=true"

HATCH_CA=/usr/local/share/ca-certificates/hatch-egress-ca.crt
if [ -f "$HATCH_CA" ]; then
  TRUSTSTORE=/tmp/cacerts-hatch
  if [ ! -f "$TRUSTSTORE" ]; then
    cp "$JAVA_HOME/lib/security/cacerts" "$TRUSTSTORE"
    keytool -importcert -noprompt -alias hatch-egress-ca \
      -file "$HATCH_CA" -keystore "$TRUSTSTORE" -storepass changeit >/dev/null
  fi
  export JAVA_TOOL_OPTIONS="$JAVA_TOOL_OPTIONS -Djavax.net.ssl.trustStore=$TRUSTSTORE -Djavax.net.ssl.trustStorePassword=changeit"
fi

# Gradle lê systemProp.* de $GRADLE_USER_HOME/gradle.properties; o user.home
# do Java aqui é o do passwd (não o $HOME do shell).
GRADLE_HOME_DIR="${GRADLE_USER_HOME:-$(getent passwd "$(id -u)" | cut -d: -f6)/.gradle}"
PROPS_FILE="$GRADLE_HOME_DIR/gradle.properties"
PROPS_BACKUP=""
cleanup() {
  if [ -n "$PROPS_BACKUP" ]; then
    mv "$PROPS_BACKUP" "$PROPS_FILE"
  elif [ -n "${https_proxy:-}" ]; then
    rm -f "$PROPS_FILE"
  fi
}
trap cleanup EXIT

if [ -n "${https_proxy:-}" ]; then
  mkdir -p "$GRADLE_HOME_DIR"
  if [ -f "$PROPS_FILE" ]; then
    PROPS_BACKUP="$PROPS_FILE.bak-imperio"
    cp "$PROPS_FILE" "$PROPS_BACKUP"
  fi
  python3 - "$PROPS_FILE" <<'PY'
import os, sys
from urllib.parse import urlparse, unquote
u = urlparse(os.environ["https_proxy"])
lines = []
for s in ("http", "https"):
    lines += [f"systemProp.{s}.proxyHost={u.hostname}",
              f"systemProp.{s}.proxyPort={u.port}",
              f"systemProp.{s}.proxyUser={unquote(u.username or '')}",
              f"systemProp.{s}.proxyPassword={unquote(u.password or '')}",
              f"systemProp.{s}.nonProxyHosts=localhost|127.0.0.1"]
open(sys.argv[1], "w").write("\n".join(lines) + "\n")
PY
fi

mkdir -p build
godot --headless --path . --export-debug "Android" build/ImperioShinobi.apk
ls -la build/ImperioShinobi.apk
