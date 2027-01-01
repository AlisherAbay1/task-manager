#!/usr/bin/env bash
# Запускает чистый эмулятор «phone» и ждёт, пока Android загрузится. Прежний,
# если он есть, закрывает.
set -euo pipefail

pkill -f qemu-system || true
while pgrep -f qemu-system > /dev/null; do sleep 1; done
adb kill-server || true

"$ANDROID_HOME/emulator/emulator" -avd phone -wipe-data -no-window -no-audio \
  -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 4096 \
  >> emulator.log 2>&1 &
timeout 300 sh -c \
  'until adb shell getprop sys.boot_completed 2>&1 | grep -qx 1; do sleep 2; done'
adb shell 'settings put global window_animation_scale 0;
  settings put global transition_animation_scale 0;
  settings put global animator_duration_scale 0'
