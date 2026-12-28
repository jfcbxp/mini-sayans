#!/usr/bin/env bash
# Compila o plugin de notificações em ShinobiNotifications.aar sem Gradle:
# javac contra android.jar + classes.jar do godot-lib (template 4.4.1).
# Requer: ~/workspace/tools/env.sh (JDK17 + Android SDK) e templates Godot.
set -euo pipefail
source "$HOME/workspace/tools/env.sh"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ANDROID_JAR="$ANDROID_HOME/platforms/android-34/android.jar"
TEMPLATES="$HOME/.local/share/godot/export_templates/4.4.1.stable"
cd "$WORK"
unzip -o -q "$TEMPLATES/android_source.zip" 'libs/debug/godot-lib.template_debug.aar'
unzip -o -q libs/debug/godot-lib.template_debug.aar classes.jar
mv classes.jar godot-classes.jar

# Firebase Messaging (FCM) só p/ compilar; no APK entra via dependência
# Gradle declarada em export_plugin.gd.
mkdir -p fb && cd fb
for a in "com/google/firebase/firebase-messaging/24.1.0/firebase-messaging-24.1.0" \
         "com/google/firebase/firebase-common/21.0.0/firebase-common-21.0.0" \
         "com/google/android/gms/play-services-tasks/18.2.0/play-services-tasks-18.2.0" \
         "com/google/android/gms/play-services-basement/18.4.0/play-services-basement-18.4.0"; do
  f="$(basename "$a")"
  [ -f "$f.aar" ] || curl -sLO "https://dl.google.com/dl/android/maven2/$a.aar"
  mkdir -p "$f" && unzip -o -q "$f.aar" classes.jar -d "$f"
done
cd ..
FB_CP="$(ls fb/*/classes.jar | paste -sd:)"
mkdir -p classes aar
javac -encoding UTF-8 -source 17 -target 17 -cp "$ANDROID_JAR:godot-classes.jar:$FB_CP" \
  -d classes "$HERE"/src/com/jfc/shinobi/*.java
# classes.jar do AAR só com as nossas classes (godot-lib já vai no app)
(cd classes && jar cf ../aar/classes.jar com)
cp "$HERE/AndroidManifest.xml" aar/AndroidManifest.xml
touch aar/R.txt
(cd aar && zip -q -r "$HERE/ShinobiNotifications.aar" AndroidManifest.xml classes.jar R.txt)
echo "OK: $HERE/ShinobiNotifications.aar"
unzip -l "$HERE/ShinobiNotifications.aar"
