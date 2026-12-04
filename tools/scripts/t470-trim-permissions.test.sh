#!/usr/bin/env bash
# t470-trim-permissions.test.sh — доказ, що обрізання дозволів на T470 (hart-inbox #32)
# показує зміни, нічого не змінивши; змінює лише з --apply і з копією поза репо; не
# губить черги A8; і за відмови інсталятора не чіпає нічого.
#
# Що СПРАВЖНЄ: сам скрипт і профіль оркестратора з репозиторію.
# Що ПІДМІНЕНО: репозиторій — тимчасовий git; інсталятор — заглушка (TRIM_INSTALLER),
# яка робить те, що робить --replace з allow (рівно профіль), і записує свої виклики.
# Сам --replace доводить install-orchestrator-profile.test.sh (сценарій 22).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${TRIM_UNDER_TEST:-$HERE/t470-trim-permissions.sh}"
REAL_PROFILE="$REPO_ROOT/.claude/settings.orchestrator.json"
fail=0
T=""
trap 'rm -rf ${T:+"$T"}' EXIT
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${TRIM_UNDER_TEST:-}" ]] || exit 1
}

# Накопичене на T470 (зразки з hart-inbox #32) — те, що мусить зникнути.
DIRTY='{"permissions":{"allow":["Bash(ssh a8-ts *)","Bash(python3 -)","Bash(gh api *)","Bash(ssh a8-ctl *)"]}}'

setup() { # setup [файл-профілю]
  T="$(mktemp -d)"
  git -C "$T" init -q
  git -C "$T" config user.email t@example.com
  git -C "$T" config user.name t
  mkdir -p "$T/.claude" "$T/tools/scripts"
  printf '{}\n' >"$T/.claude/settings.json"
  cp "${1:-$REAL_PROFILE}" "$T/.claude/settings.orchestrator.json"
  git -C "$T" add .claude
  git -C "$T" commit -qm init
  # Заглушка інсталятора: --replace → allow рівно профіль; лог викликів.
  cat >"$T/stub.sh" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$STUB_LOG"
[[ "$1" == --replace && -n "${STUB_FAIL:-}" ]] && { echo "відмова заглушки" >&2; exit 2; }
if [[ "$1" == --replace ]]; then
  l="$STUB_ROOT/.claude/settings.local.json"
  cur='{}'; [[ -s "$l" ]] && cur="$(cat "$l")"
  jq --slurpfile p "$STUB_ROOT/.claude/settings.orchestrator.json" \
    '.permissions.allow = $p[0].permissions.allow' <<<"$cur" >"$l"
fi
exit 0
STUB
  export TRIM_INSTALLER="$T/stub.sh" STUB_LOG="$T/stub.log" STUB_ROOT="$T"
  export FLATCRAFT_BACKUP_DIR="$T/backups"
  : >"$STUB_LOG"
  unset STUB_FAIL
}
teardown() { rm -rf "$T"; T=""; }
run() { (cd "$T" && bash "$SCRIPT" "$@" 2>&1); }
sums() { sha256sum "$T/.claude/settings.json" "$T/.claude/settings.local.json" 2>/dev/null; }

# ─── 1. Без аргументів — лише показ; нічого не змінено, інсталятор не кликано ──
setup
echo "$DIRTY" >"$T/.claude/settings.json"
echo '{"permissions":{"allow":["Bash(echo раз)"],"deny":["Bash(rm *)"]}}' >"$T/.claude/settings.local.json"
before="$(sums)"
out="$(run)"
rc=$?
[[ $rc == 0 && "$(sums)" == "$before" && ! -s "$T/stub.log" && ! -d "$T/backups" ]] &&
  ok "показ: файли ті самі, інсталятор не кликано, копій немає" || bad "показ щось змінив (rc=$rc): $out"
for s in 'Bash(ssh a8-ts *)' 'Bash(python3 -)' 'Bash(gh api *)' 'Bash(echo раз)' 'Bash(ssh a8-ctl status)'; do
  [[ "$out" == *"$s"* ]] && ok "показ називає: $s" || bad "показ не назвав $s: $out"
done
[[ "$out" == *"Нічого не змінено"* ]] && ok "показ прямо каже «Нічого не змінено»" || bad "немає «Нічого не змінено»: $out"
teardown

# ─── 2. --apply: settings.json — як у git, особистий — рівно профіль, копія поза репо
setup
echo "$DIRTY" >"$T/.claude/settings.json"
echo '{"permissions":{"allow":["Bash(echo раз)"],"deny":["Bash(rm *)"]}}' >"$T/.claude/settings.local.json"
out="$(run --apply)"
rc=$?
[[ $rc == 0 ]] && ok "--apply: код 0" || bad "--apply: код $rc — $out"
[[ -z "$(git -C "$T" status --porcelain -- .claude/settings.json)" ]] &&
  ok "settings.json збігається з git байт у байт" || bad "settings.json відрізняється від git"
[[ "$(tr '\n' ' ' <"$T/stub.log")" == "--replace --check " ]] &&
  ok "інсталятор: спершу --replace, потім --check" || bad "виклики інсталятора: $(cat "$T/stub.log")"
for r in 'Bash(ssh a8-ctl status)' 'Bash(ssh a8-ctl enqueue)' 'Bash(ssh a8-ctl requeue *)'; do
  jq -e --arg r "$r" '.permissions.allow | index($r) != null' "$T/.claude/settings.local.json" >/dev/null &&
    ok "черга A8 лишилась: $r" || bad "черга A8 загубилась: $r"
done
bk="$(find "$T/backups" -name 'settings.json.*.json')"
[[ -n "$bk" && "$(cat "$bk")" == "$DIRTY" && "$(stat -c %a "$bk")" == 600 ]] &&
  ok "копія старого settings.json — поза репо, права 600, вміст той самий" || bad "копії немає чи вона не та: $bk"
[[ "$out" == *"cp '$bk'"* ]] && ok "друкує команду відкату" || bad "немає команди відкату: $out"
[[ ! -e "$T/.claude/settings.json.tmp" ]] && ok "тимчасового файла не лишилось" || bad "лишився settings.json.tmp"
teardown

# ─── 3. Інсталятор відмовив — settings.json не змінено, код не 0 ───────────────
setup
echo "$DIRTY" >"$T/.claude/settings.json"
before="$(sums)"
out="$(STUB_FAIL=1 run --apply)"
rc=$?
[[ $rc != 0 && "$(sums)" == "$before" && -z "$(find "$T/backups" -name 'settings.json.*' 2>/dev/null)" ]] &&
  ok "відмова інсталятора: нічого не змінено (rc=$rc)" || bad "після відмови інсталятора файл змінено (rc=$rc): $out"
teardown

# ─── 4. Профіль на HEAD без правил черги A8 — відмова до будь-якої зміни ──────
p="$(mktemp)"
jq '.permissions.allow -= ["Bash(ssh a8-ctl enqueue)"]' "$REAL_PROFILE" >"$p"
setup "$p"
echo "$DIRTY" >"$T/.claude/settings.json"
before="$(sums)"
out="$(run --apply)"
rc=$?
[[ $rc == 2 && "$(sums)" == "$before" && ! -s "$T/stub.log" && "$out" == *"a8-ctl enqueue"* ]] &&
  ok "профіль без черги A8 — відмова, нічого не змінено" || bad "профіль без черги A8 пройшов (rc=$rc): $out"
teardown
rm -f "$p"

# ─── 5. Профіль у робочому дереві не як на HEAD — відмова ─────────────────────
setup
jq '.permissions.allow += ["Bash(echo зайве)"]' "$T/.claude/settings.orchestrator.json" >"$T/x" &&
  mv "$T/x" "$T/.claude/settings.orchestrator.json"
out="$(run --apply)"
rc=$?
[[ $rc == 2 && ! -s "$T/stub.log" ]] && ok "змінений профіль у дереві — відмова" || bad "змінений профіль пройшов (rc=$rc): $out"
teardown

# ─── 6. Невідомий аргумент або два — відмова, нічого не змінено ───────────────
for args in "--force" "--apply --apply" "apply"; do
  setup
  echo "$DIRTY" >"$T/.claude/settings.json"
  before="$(sums)"
  # shellcheck disable=SC2086 # аргументи навмисно розбиваються
  out="$(run $args)"
  rc=$?
  [[ $rc == 2 && "$(sums)" == "$before" && ! -s "$T/stub.log" ]] &&
    ok "аргументи «$args» — відмова" || bad "аргументи «$args» прийнято (rc=$rc)"
  teardown
done

# ─── 7. Уже чисто — --apply нічого не копіює й не ламає ───────────────────────
setup
out="$(run --apply)"
rc=$?
[[ $rc == 0 && -z "$(git -C "$T" status --porcelain -- .claude/settings.json)" ]] &&
  [[ -z "$(find "$T/backups" -name 'settings.json.*' 2>/dev/null)" ]] &&
  ok "уже як у git — без копії settings.json, код 0" || bad "чистий стан: rc=$rc — $out"
teardown

# ─── 8. Мутації: кожна гарантія тримається хоч одним тестом ───────────────────
mutate() { # mutate <назва> <було> <стало>
  local m
  m="$(mktemp)"
  python3 - "$SCRIPT" "$m" "$2" "$3" <<'PY' || { bad "мутант «$1»: «було» не знайдено рівно раз"; return; }
import sys
src, dst, a, b = sys.argv[1:5]
s = open(src, encoding="utf-8").read()
if s.count(a) != 1:
    sys.exit(1)
open(dst, "w", encoding="utf-8").write(s.replace(a, b))
PY
  if TRIM_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
    bad "мутант вижив: $1"
  else
    ok "мутанта вбито: $1"
  fi
  rm -f "$m"
}
if [[ -z "${TRIM_UNDER_TEST:-}" ]] && ((fail == 0)); then
  # shellcheck disable=SC2016 # дослівний текст скрипта
  {
    mutate 'показ змінює файли' 'if [[ "$MODE" != --apply ]]; then' 'if false; then'
    mutate 'інсталятор --replace не кликано' 'if ! bash "$INSTALLER" --replace; then' 'if false; then'
    mutate 'немає копії' '    cp -p "$TRACKED" "$tracked_backup"' '    :'
    mutate 'черга A8 не перевіряється' '  jq -e --arg r "$r" '"'"'(.permissions.allow // []) | index($r) != null'"'"' <<<"$profile" >/dev/null || {' '  true || {'
    mutate 'профіль у дереві не звіряється' 'if ! git -C "$ROOT" diff --quiet HEAD -- "$PROFILE_PATH"; then' 'if false; then'
    mutate 'зайві аргументи' 'if (($# > 1)) || [[' 'if false && [['
  }
fi

((fail == 0)) && echo "Усі тести пройдено." || echo "Є провали."
exit "$fail"
