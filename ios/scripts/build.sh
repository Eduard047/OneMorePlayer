#!/bin/bash
# Сборка приложения и тестов без запуска.
#   scripts/build.sh            для симулятора (Debug)
#   scripts/build.sh device     для iPhone без подписи (Debug), только проверить компиляцию
#   scripts/build.sh release    для iPhone без подписи (Release), и проверить, что образца видео внутри нет
set -euo pipefail
source "$(dirname "$0")/common.sh"

project=(-project OneMore.xcodeproj -scheme OneMore -derivedDataPath build/DerivedData)
case "${1:-simulator}" in
  simulator)
    run_xcodebuild build/build.log "${project[@]}" -destination 'generic/platform=iOS Simulator' build-for-testing
    ;;
  device)
    run_xcodebuild build/build-device.log "${project[@]}" -destination 'generic/platform=iOS' \
      CODE_SIGNING_ALLOWED=NO build
    ;;
  release)
    run_xcodebuild build/build-release.log "${project[@]}" -destination 'generic/platform=iOS' \
      -configuration Release CODE_SIGNING_ALLOWED=NO build
    app=build/DerivedData/Build/Products/Release-iphoneos/OneMore.app
    if [ ! -d "$app" ]; then
      echo "Не нашёл собранное приложение: $app"
      exit 1
    fi
    if [ -e "$app/sample.mp4" ]; then
      echo "Ошибка: образец sample.mp4 попал в релизную сборку."
      exit 1
    fi
    echo "Образца видео в релизной сборке нет."
    ;;
  *)
    echo "Неизвестный вариант: $1 (simulator, device или release)"
    exit 2
    ;;
esac
