#!/bin/bash
# Тесты на симуляторе: части на AVFoundation (OneMoreTests) и интерфейс (OneMoreUITests).
#   scripts/test-ui.sh                          все тесты на последнем установленном iPhone
#   SIM_KIND=iPad scripts/test-ui.sh            на iPad
#   SIM_ID=<идентификатор> scripts/test-ui.sh   на выбранном симуляторе
#   scripts/test-ui.sh -only-testing:OneMoreUITests
set -euo pipefail
source "$(dirname "$0")/common.sh"

id=$(pick_simulator || true)
if [ -z "$id" ]; then
  echo "Нет подходящего симулятора. Список: xcrun simctl list devices available"
  echo "Установить: Xcode > Settings > Components (или Platforms) > iOS."
  exit 1
fi
echo "Симулятор: $(xcrun simctl list devices available | grep "$id" | sed 's/^ *//')"

result=build/tests.xcresult
rm -rf "$result" build/screenshots
status=0
run_xcodebuild build/test.log -project OneMore.xcodeproj -scheme OneMore -derivedDataPath build/DerivedData \
  -destination "platform=iOS Simulator,id=$id" -resultBundlePath "$result" \
  -parallel-testing-enabled NO "$@" test || status=$?

grep -E "Test Case .*(passed|failed)|Executed [0-9]+ test" build/test.log | tail -30 || true
if xcrun xcresulttool export attachments --path "$result" --output-path build/screenshots > /dev/null 2>&1; then
  echo "Снимки экрана: $PWD/build/screenshots"
else
  echo "Снимки экрана смотрите в отчёте: open $PWD/$result"
fi
exit $status
