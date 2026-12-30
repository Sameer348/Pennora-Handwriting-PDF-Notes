#!/bin/bash
# Installs the self-running build on the attached emulator, takes pictures and fails on any error.
id=com.pennora.handwritingnotes.pdfeditor
mkdir -p shots
adb install -r build/app/outputs/flutter-apk/app-debug.apk || exit 1
for p in RECORD_AUDIO POST_NOTIFICATIONS; do adb shell pm grant $id android.permission.$p; done
adb logcat -c
adb shell monkey -p $id -c android.intent.category.LAUNCHER 1 > /dev/null
for n in $(seq 80); do
  sleep 3
  adb exec-out screencap -p > shots/android-$(printf %02d $n).png
  adb logcat -d | grep -q 'AUTOPLAY done' && break
done
adb logcat -d > shots/logcat.txt
grep AUTOPLAY shots/logcat.txt | tee shots/android.txt
grep -A25 'FATAL EXCEPTION' shots/logcat.txt | head -60
grep -q 'AUTOPLAY done' shots/android.txt && ! grep -q ERROR shots/android.txt || exit 1
# The store build itself must open too.
adb uninstall $id > /dev/null
adb install -r build/app/outputs/flutter-apk/app-release.apk || exit 1
adb logcat -c
adb shell monkey -p $id -c android.intent.category.LAUNCHER 1 > /dev/null
sleep 12
adb exec-out screencap -p > shots/release.png
adb logcat -d | grep -A25 'FATAL EXCEPTION'
adb shell pidof $id
