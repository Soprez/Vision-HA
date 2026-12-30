#!/bin/bash
# Essai jetable : le vrai écran de scan (recette passée par R8) sur un émulateur dont la caméra montre un QR.
set -u
API=$1; PKG=org.soprez.vision.recette; S=$PWD/sortie; mkdir -p $S
export PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH
qr() { qrencode -o /tmp/q.png -s 9 -m 4 "$1"; [ -f /tmp/ff.pid ] && kill $(cat /tmp/ff.pid) 2>/dev/null; sleep 1
  ffmpeg -loglevel error -re -loop 1 -i /tmp/q.png -vf "scale=-1:400,pad=640:480:(ow-iw)/2:(oh-ih)/2:white,format=yuyv422" -r 15 -f v4l2 /dev/video0 >$S/ffmpeg.log 2>&1 & echo $! >/tmp/ff.pid; sleep 2; }
textes() { for i in 1 2 3 4 5; do adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1 && adb shell cat /sdcard/u.xml | grep -o 'text="[^"]\+"' && return; sleep 2; done; }
toucher() { adb shell uiautomator dump /sdcard/u.xml >/dev/null; b=$(adb shell cat /sdcard/u.xml | grep -oiE "<node[^>]*(text|resource-id)=\"[^\"]*$1[^\"]*\"[^>]*>" | grep -o 'bounds="[^"]*"' | head -1 | grep -oE '[0-9]+' | tr '\n' ' '); [ -z "$b" ] && return 1; set -- $b; adb shell input tap $((($1+$3)/2)) $((($2+$4)/2)); }
attendre() { for i in $(seq 1 25); do t=$(textes); echo "$t" | grep -qiE "$1" && { echo "OK : $2"; echo "$t" | grep -iE "$1"; return 0; }; sleep 2; done; echo "ECHEC : $2"; echo "$t"; ECHEC=1; }
ECHEC=0
qr "https://example.org/bonjour"
emulator -webcam-list
emulator -avd essai -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -camera-back webcam0 -camera-front emulated >$S/emulateur.log 2>&1 &
timeout 420 adb wait-for-device; for i in $(seq 1 150); do [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break; sleep 3; done
sleep 40; adb root; sleep 5; adb wait-for-device; adb logcat -c
adb install app-recette.apk || exit 1
echo "== $(adb shell getprop ro.build.version.release)"
adb shell am start -n $PKG/org.soprez.vision.ScanActivity; sleep 6; adb exec-out screencap -p >$S/1-permission.png
textes; toucher 'permission_allow_foreground_only_button' || toucher 'permission_allow_button' || toucher 'allow'; sleep 6
adb exec-out screencap -p >$S/2-camera.png
adb shell dumpsys package $PKG | grep -m1 'CAMERA: granted'
attendre "Vision pairing QR" "un QR ordinaire est lu et refusé"; adb exec-out screencap -p >$S/3-qr-ordinaire.png
adb shell input keyevent HOME; sleep 3; adb shell am start -n $PKG/org.soprez.vision.ScanActivity; sleep 5
attendre "Vision pairing QR" "retour après l'accueil : la caméra repart"
adb shell am force-stop $PKG
python3 - >$S/serveur.log 2>&1 <<'P' &
from http.server import *
class H(BaseHTTPRequestHandler):
    def do_POST(s):
        n=int(s.headers.get('content-length') or 0); print('POST',s.path,'jeton-essai' in s.rfile.read(n).decode(),flush=True)
        s.send_response(404); s.send_header('content-length','2'); s.end_headers(); s.wfile.write(b'{}')
HTTPServer(('127.0.0.1',8123),H).serve_forever()
P
qr "vision://appairage?v=1&adresse=http%3A%2F%2F10.0.2.2%3A8123&jeton=jeton-essai"
adb shell am start -n $PKG/org.soprez.vision.ScanActivity
attendre "no longer valid" "un QR d'appairage est lu et son jeton envoyé (faux serveur : refus attendu)"; adb exec-out screencap -p >$S/4-appairage.png
cat $S/serveur.log; grep -q 'appairage/jeton True' $S/serveur.log || ECHEC=1
adb logcat -d >$S/logcat.txt; echo "== plantages"; grep -A14 'FATAL EXCEPTION: ' $S/logcat.txt | grep -A14 'main' && ECHEC=1
echo '== journal'; cat $S/ffmpeg.log | tail -5; grep -iE 'Fatal signal|has died|CameraX|Camera2Camera|CameraStateMachine|EmulatedCamera|qemu.*camera|goldfish.*camera|Camera3-|ImageAnalysis' $S/logcat.txt | grep -viE 'watchdog|dex2oat|PackageParser|onPackage|r8-map|java.util|java.lang.Thread' | cut -c1-200 | head -110
for f in 2-camera 4-appairage; do echo "== image $f"; ffmpeg -loglevel error -y -i $S/$f.png -vf scale=240:-1 -q:v 9 /tmp/$f.jpg && base64 -w 400 /tmp/$f.jpg; echo '== fin image'; done
adb emu kill; exit $ECHEC
