#!/bin/bash
# Тесты чистой логики (PlayerCore) на самом Mac. Симулятор не нужен.
set -euo pipefail
source "$(dirname "$0")/common.sh"

expected=0cd76dc7a2e58bdf5ea908b6eeb3132fbbf10991107bb0cfc618417d6881b2ae
for file in docs/gesture-cases.json PlayerCore/Tests/PlayerCoreTests/Resources/gesture-cases.json; do
  actual=$(shasum -a 256 "$file" | cut -d' ' -f1)
  if [ "$actual" != "$expected" ]; then
    echo "Файл $file изменён. Это эталон поведения, его менять нельзя."
    exit 1
  fi
done

swift test --package-path PlayerCore --scratch-path build/spm "$@"
