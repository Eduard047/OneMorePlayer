# Общее для скриптов. Не запускается сам по себе.
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build

# Выбирает установленный симулятор: SIM_ID, если задан, иначе последний подходящий
# из самой новой версии iOS. SIM_KIND=iPad выберет планшет.
pick_simulator() {
  if [ -n "${SIM_ID:-}" ]; then
    echo "$SIM_ID"
    return
  fi
  xcrun simctl list devices available \
    | awk -v kind="${SIM_KIND:-iPhone}" '/^-- iOS /{ios=1; next} /^-- /{ios=0} ios && index($0, kind)' \
    | grep -oE '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' \
    | tail -1
}

# Запускает xcodebuild, пишет всё в журнал и показывает только главное.
run_xcodebuild() {
  local log="$1"
  shift
  echo "Журнал: $PWD/$log"
  if xcodebuild "$@" > "$log" 2>&1; then
    echo "Успешно. Разных предупреждений: $(grep -E 'warning:' "$log" | sort -u | wc -l | tr -d ' ')"
  else
    grep -E 'error:|Testing failed|Failing tests|\*\* [A-Z ]+ FAILED' "$log" | sort -u | head -60 || true
    echo "Не получилось. Полный журнал: $PWD/$log"
    return 1
  fi
}
