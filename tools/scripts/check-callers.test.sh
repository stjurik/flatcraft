#!/usr/bin/env bash
# check-callers.test.sh — доказ, що покинутий скрипт робить CI червоним (#285).
#
# Три частини: справжній репозиторій мусить бути зеленим (це і є сама перевірка в CI);
# синтетичні репозиторії — по одному на кожне правило «що є викликом»; мутанти —
# зламане правило мусить зробити набір червоним.
#
# Запуск: bash tools/scripts/check-callers.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="$HERE/check-callers.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  # Мутанту досить одного падіння — далі не ганяємо.
  [[ -n "${QUIET:-}" ]] && exit 1
  echo "✗ $1"
  fail=1
}

n=0
new() { # new — чистий репозиторій у $R зі скриптом x.sh, якого ніхто не кличе
  n=$((n + 1))
  R="$TMP/r$n"
  mkdir -p "$R"
  git init -q "$R"
  put tools/scripts/x.sh '#!/usr/bin/env bash'
}
put() { # put <шлях> <рядок>…
  mkdir -p "$(dirname "$R/$1")"
  printf '%s\n' "${@:2}" >"$R/$1"
}
except() { put tools/uncalled-scripts.tsv "$(printf '%s\t%s\t%s\t%s' "$@")"; }
expect() { # expect <назва> <код> [<фрагмент виводу>]
  local out rc=0
  git -C "$R" add -A
  out="$(python3 "$SCRIPT" --root "$R" 2>&1)" || rc=$?
  if [[ "$rc" == "$2" && "$out" == *"${3:-}"* ]]; then ok "$1"; else
    bad "$1 — очікував [$2] '${3:-}', отримав [$rc] '$out'"
  fi
}

X=tools/scripts/x.sh
ORPHAN="$X: ніхто не кличе"

run_scenarios() {
  # ─── покинутий ───
  new; expect "ніхто не кличе → червоний" 1 "$ORPHAN"
  new; put tools/scripts/x.test.sh "bash $X"
  put .github/workflows/ci.yml 'run: bash tools/scripts/x.test.sh'
  expect "кличе лише власний тест → червоний" 1 "$ORPHAN"
  new; put .github/workflows/ci.yml "# run: bash $X"
  expect "лише коментар у workflow → червоний" 1 "$ORPHAN"
  new; put .claude/settings.json "{\"permissions\":{\"allow\":[\"Bash(bash $X)\"]}}"
  expect "лише дозвіл у профілі → червоний" 1 "$ORPHAN"
  new; put docs/03_DECISIONS.md "\`bash $X\`"
  expect "лише документ поза переліком → червоний" 1 "$ORPHAN"
  new; put CLAUDE.md "Скрипт $X існує, x.sh теж"
  expect "згадка в інструкції без коду → червоний" 1 "$ORPHAN"
  new; put infra/ansible/roles/r/tasks/verify.yml "    argv: [$X]"
  expect "лише звірка у verify.yml → червоний" 1 "$ORPHAN"
  new; put tools/scripts/y.sh 'bash x.sh'; put $X 'bash y.sh'
  expect "два покинуті кличуть одне одного → червоний" 1 "$ORPHAN"
  new; put .github/workflows/ci.yml 'run: bash tools/scripts/y.sh'
  put tools/scripts/y.sh "allow='Bash(bash $X)'"
  expect "рядок дозволу в живому скрипті → червоний" 1 "$ORPHAN"
  new; put .github/workflows/ci.yml 'run: bash tools/scripts/pre-x.sh'
  expect "ім'я — лише частина іншого → червоний" 1 "$ORPHAN"
  new; put package.json "{\"scripts\":{\"x\":\"bash $X\"}}"
  expect "команда package.json, якої ніхто не кличе → червоний" 1 "$ORPHAN"
  new; put CLAUDE.md '`pnpm --filter @a/other x`'
  put packages/a/package.json '{"name":"@a/a","scripts":{"x":"bash ../../tools/scripts/x.sh"}}'
  expect "pnpm-команда іншого пакета → червоний" 1 "$ORPHAN"

  new; put .github/workflows/ci.yml 'run: python3 tools/scripts/y.py'
  put tools/scripts/y.py '"""Замість x.sh."""'
  expect "docstring живого скрипта → червоний" 1 "$ORPHAN"

  # ─── виклик є ───
  new; put .github/workflows/ci.yml "run: bash $X"
  expect "workflow → зелений" 0
  new; put infra/docker/api.Dockerfile "COPY $X /x.sh"
  expect "Dockerfile → зелений" 0
  new; put .claude/settings.json "{\"hooks\":{\"Stop\":[{\"hooks\":[{\"command\":\"$X\"}]}]}}"
  expect "хук Claude → зелений" 0
  new; put CLAUDE.md "Запусти \`bash $X --all\`."
  expect "команда в чинній інструкції → зелений" 0
  new; put .github/workflows/ci.yml 'run: bash tools/scripts/y.sh'
  put tools/scripts/y.sh 'bash "$HERE/x.sh"'
  expect "живий скрипт кличе інший → зелений" 0
  new; put infra/ansible/roles/r/tasks/main.yml '- name: Copy' '  copy:' \
    '    src: "../../tools/scripts/{{ item }}.sh"' '  loop:' '    - y' '    - x'
  expect "цикл Ansible → зелений" 0
  new; put package.json "{\"scripts\":{\"build\":\"tsc\",\"prebuild\":\"bash $X\"}}"
  expect "prebuild → зелений" 0
  new; put CLAUDE.md '`pnpm go`'
  put package.json '{"scripts":{"go":"pnpm --filter @a/a x"}}'
  put packages/a/package.json '{"name":"@a/a","scripts":{"x":"bash ../../tools/scripts/x.sh"}}'
  expect "pnpm через кореневу команду → зелений" 0
  new; put .github/workflows/ci.yml "run: bash $X && node dist/scripts/job.js"
  put apps/a/src/scripts/job.ts 'export {}'
  expect "TS кличуть зібраним .js → зелений" 0

  # ─── винятки ───
  new; except $X руками "разова дія" -
  expect "виняток «руками» → зелений" 0
  new; except $X чекає "таймер" '#12'
  expect "виняток «чекає» з issue → зелений" 0
  new; except $X руками "причина" -; put $X 'bash y.sh'; put tools/scripts/y.sh ''
  expect "що кличе виняток — не покинуте → зелений" 0
  new; except $X чекає "таймер" -
  expect "«чекає» без issue → червоний" 1 "без номера"
  new; except $X колись "причина" -
  expect "невідомий тип → червоний" 1 "тип «колись»"
  new; except $X руками "" -
  expect "порожня причина → червоний" 1 "4 непорожні"
  new; except $X руками "причина" -; put CLAUDE.md "\`bash $X\`"
  expect "виняток, який уже кличуть → червоний" 1 "уже кличе CLAUDE.md"
  new; except tools/scripts/gone.sh руками "причина" -; put CLAUDE.md "\`bash $X\`"
  expect "виняток без файла → червоний" 1 "gone.sh немає"

  # ─── нічого перевіряти ───
  new; rm "$R/$X"
  expect "жодного скрипта → збій, а не «зелено»" 2
}

run_scenarios

# Сама перевірка: поточний код із поясненими винятками.
if out="$(python3 "$SCRIPT" --root "$ROOT" 2>&1)"; then ok "справжній репозиторій: $out"; else
  bad "справжній репозиторій:"
  echo "$out"
fi

# Навмисно покинутий скрипт у копії справжнього репозиторію.
R="$TMP/real"
mkdir -p "$R"
git -C "$ROOT" ls-files -z | (cd "$ROOT" && xargs -0 cp --parents -t "$R" 2>/dev/null)
git init -q "$R"
put tools/scripts/abandoned-probe.sh '#!/usr/bin/env bash'
expect "покинутий скрипт поруч зі справжніми → червоний" 1 "abandoned-probe.sh: ніхто не кличе"

# ─── мутанти ─── (паралельно, кожен у своїй підоболонці й теці)
mutate() { # mutate <назва> <що> <на що>
  m=$((m + 1))
  local dir="$TMP/m$m"
  mkdir -p "$dir"
  (
    if ! FROM="$2" TO="$3" python3 - "$SCRIPT" "$dir/mutant.py" <<'PY'
import os, sys
text = open(sys.argv[1], encoding="utf-8").read()
if text.count(os.environ["FROM"]) != 1:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(os.environ["FROM"], os.environ["TO"]))
PY
    then
      echo "✗ мутант «$1» не застосувався" >"$dir/verdict"
      exit
    fi
    if (SCRIPT="$dir/mutant.py" TMP="$dir" QUIET=1; run_scenarios); then
      echo "✗ мутант вижив: $1" >"$dir/verdict"
    else
      echo "✓ мутант убито: $1" >"$dir/verdict"
    fi
  ) &
}
m=0
mutate "тест рахується викликом" ' and ".test." not in f' ''
mutate "коментар рахується викликом" 'return re.sub(r"(?m)(^|\s)#.*", r"\1", text)' 'return text'
mutate "дозволи профілю рахуються" 'json.loads(repo.read(f)).get("hooks", {})' '{"command": repo.read(f)}'
mutate "дозвіл у скрипті рахується" 're.sub(r"Bash\([^)\n]*\)", "", without_comments(s, repo.read(s)))' 'without_comments(s, repo.read(s))'
mutate "verify.yml рахується" '(?!.*/verify\.yml$)' ''
mutate "проза інструкції рахується" 'markdown_code(repo.read(f)) for f in DOCS' 'repo.read(f) for f in DOCS'
mutate "цикл Ansible не розгорнуто" 'return "\n".join(out)' 'return text'
mutate "фільтр пакета ігнорується" 'if filtered and filtered.group(1) == repo.packages[f].get("name"):' 'if filtered:'
mutate "зайвий виняток мовчить" 'if script in called:' 'if False:'
mutate "покинутий мовчить" 'if script not in reachable:' 'if False:'
mutate "docstring рахується" 'if re.search(r"\.py(?:\.j2)?$", path):' 'if False:'
mutate "виняток без issue проходить" 'if kind == "чекає" and' 'if False and'
wait
for ((i = 1; i <= m; i++)); do
  cat "$TMP/m$i/verdict" || fail=1
  grep -q '^✓' "$TMP/m$i/verdict" || fail=1
done

if [[ $fail == 0 ]]; then echo "check-callers: усі перевірки пройдено"; else echo "check-callers: є падіння" >&2; fi
exit "$fail"
