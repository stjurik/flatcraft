#!/usr/bin/env bash
# t470-trim-permissions.test.sh — доказ, що обрізання дозволів на T470 (hart-inbox #32)
# показує зміни, нічого не змінивши; змінює лише з --apply, з копією поза репо; не
# губить черги A8; за відмови інсталятора не чіпає нічого; і виконується лише з
# `~/hart` на main, що збігається з origin/main, кодом, що збігається з HEAD (#343).
#
# Що СПРАВЖНЄ: сам скрипт (його копія закомічена в тимчасовий репозиторій) і профіль
# оркестратора з репозиторію.
# Що ПІДМІНЕНО: «~/hart» — тимчасовий git із bare-origin; інсталятор — заглушка
# (TRIM_INSTALLER), яка робить те, що робить --replace з allow (рівно профіль), і
# записує свої виклики. Сам --replace доводить install-orchestrator-profile.test.sh.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${TRIM_UNDER_TEST:-$HERE/t470-trim-permissions.sh}"
REAL_PROFILE="$REPO_ROOT/.claude/settings.orchestrator.json"
SELF_REL="tools/scripts/t470-trim-permissions.sh"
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
DIRTY='{"permissions":{"allow":["Bash(ssh a8-ts *)","Bash(python3 -)","Bash(gh api *)","Bash(ssh a8-ctl *)"],"deny":["Bash(rm -rf *)"]}}'

setup() { # setup [файл-профілю]
  T="$(mktemp -d)"
  T="$(cd "$T" && pwd -P)"
  H="$T/hart"
  git init -q -b main "$H"
  git -C "$H" config user.email t@example.com
  git -C "$H" config user.name t
  mkdir -p "$H/.claude" "$H/tools/scripts"
  printf '{}\n' >"$H/.claude/settings.json"
  cp "${1:-$REAL_PROFILE}" "$H/.claude/settings.orchestrator.json"
  cp "$SCRIPT" "$H/$SELF_REL"
  git -C "$H" add -A
  git -C "$H" commit -qm init
  git clone -q --bare "$H" "$T/origin.git"
  git -C "$H" remote add origin "$T/origin.git"
  # Заглушка інсталятора: --replace → allow рівно профіль; --check → STUB_CHECK_RC;
  # STUB_DIRTY_ON_CHECK — під час --check ще раз зіпсувати settings.json.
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
if [[ "$1" == --check ]]; then
  [[ -z "${STUB_DIRTY_ON_CHECK:-}" ]] || echo '{"x":1}' >"$STUB_ROOT/.claude/settings.json"
  exit "${STUB_CHECK_RC:-0}"
fi
exit 0
STUB
  export TRIM_INSTALLER="$T/stub.sh" STUB_LOG="$T/stub.log" STUB_ROOT="$H"
  export FLATCRAFT_BACKUP_DIR="$T/backups" TRIM_HART_DIR="$H" TRIM_TEST=1
  : >"$STUB_LOG"
  unset STUB_FAIL STUB_CHECK_RC STUB_DIRTY_ON_CHECK
}
teardown() { rm -rf "$T"; T=""; }
run() { (cd "$H" && bash "$SELF_REL" "$@" 2>&1); }
sums() { sha256sum "$H/.claude/settings.json" "$H/.claude/settings.local.json" 2>/dev/null; }
clean_tracked() { [[ -z "$(git -C "$H" status --porcelain -- .claude/settings.json)" ]]; }
untouched() { # untouched <before> — файли ті самі, інсталятор не кликано, копій немає
  [[ "$(sums)" == "$1" && ! -s "$T/stub.log" && -z "$(find "$T/backups" -name 'settings.json.*' 2>/dev/null)" ]]
}

# ─── 1. Без аргументів — лише показ; нічого не змінено, інсталятор не кликано ──
setup
echo "$DIRTY" >"$H/.claude/settings.json"
echo '{"permissions":{"allow":["Bash(echo раз)"],"deny":["Bash(rm *)"]}}' >"$H/.claude/settings.local.json"
before="$(sums)"
out="$(run)"
rc=$?
[[ $rc == 0 ]] && untouched "$before" && [[ ! -d "$T/backups" ]] &&
  ok "показ: файли ті самі, інсталятор не кликано, копій немає" || bad "показ щось змінив (rc=$rc): $out"
for s in 'Bash(ssh a8-ts *)' 'Bash(python3 -)' 'Bash(gh api *)' 'Bash(echo раз)' 'Bash(ssh a8-ctl status)'; do
  [[ "$out" == *"$s"* ]] && ok "показ називає: $s" || bad "показ не назвав $s: $out"
done
[[ "$out" == *"deny — прибирається: 1"*'Bash(rm -rf *)'* ]] &&
  ok "показ називає й deny, що зникне з трекованого файла" || bad "показ мовчить про deny: $out"
[[ "$out" == *"Нічого не змінено"* ]] && ok "показ прямо каже «Нічого не змінено»" || bad "немає «Нічого не змінено»: $out"
teardown

# ─── 2. --apply: settings.json — як у git, особистий — рівно профіль, копія поза репо
setup
echo "$DIRTY" >"$H/.claude/settings.json"
echo '{"permissions":{"allow":["Bash(echo раз)"],"deny":["Bash(rm *)"]}}' >"$H/.claude/settings.local.json"
out="$(run --apply)"
rc=$?
[[ $rc == 0 ]] && ok "--apply: код 0" || bad "--apply: код $rc — $out"
clean_tracked && ok "settings.json збігається з git байт у байт" || bad "settings.json відрізняється від git"
[[ "$(tr '\n' ' ' <"$T/stub.log")" == "--replace --check " ]] &&
  ok "інсталятор: спершу --replace, потім --check" || bad "виклики інсталятора: $(cat "$T/stub.log")"
for r in 'Bash(ssh a8-ctl status)' 'Bash(ssh a8-ctl enqueue)' 'Bash(ssh a8-ctl requeue *)'; do
  jq -e --arg r "$r" '.permissions.allow | index($r) != null' "$H/.claude/settings.local.json" >/dev/null &&
    ok "черга A8 лишилась: $r" || bad "черга A8 загубилась: $r"
done
bk="$(find "$T/backups" -name 'settings.json.*.json')"
[[ -n "$bk" && "$(cat "$bk")" == "$DIRTY" && "$(stat -c %a "$bk")" == 600 ]] &&
  ok "копія старого settings.json — поза репо, права 600, вміст той самий" || bad "копії немає чи вона не та: $bk"
[[ "$(stat -c %a "$T/backups")" == 700 ]] && ok "тека копій створена з правами 700 (umask 077)" ||
  bad "тека копій має права $(stat -c %a "$T/backups")"
[[ "$out" == *"cp '$bk'"* ]] && ok "друкує команду відкату" || bad "немає команди відкату: $out"
[[ ! -e "$H/.claude/settings.json.tmp" ]] && ok "тимчасового файла не лишилось" || bad "лишився settings.json.tmp"
teardown

# ─── 3. Інсталятор відмовив — settings.json не змінено, код не 0 ───────────────
setup
echo "$DIRTY" >"$H/.claude/settings.json"
before="$(sums)"
out="$(STUB_FAIL=1 run --apply)"
rc=$?
[[ $rc != 0 && "$(sums)" == "$before" && -z "$(find "$T/backups" -name 'settings.json.*' 2>/dev/null)" ]] &&
  ok "відмова інсталятора: нічого не змінено (rc=$rc)" || bad "після відмови інсталятора файл змінено (rc=$rc): $out"
teardown

# ─── 4. Відмови ДО будь-якої зміни: не те дерево, не main, не origin/main, чужий код ──
refuse() { # refuse <назва> <фрагмент-відмови> [аргументи run…] — rc=2, нічого не змінено
  local name="$1" frag="$2" before out rc
  shift 2
  before="$(sums)"
  out="$(run "$@")"
  rc=$?
  [[ $rc == 2 && "$out" == *"$frag"* ]] && untouched "$before" &&
    ok "відмова: $name" || bad "не відмовив ($name, rc=$rc): $out"
}
p="$(mktemp)"
jq '.permissions.allow -= ["Bash(ssh a8-ctl enqueue)"]' "$REAL_PROFILE" >"$p"
setup "$p"
echo "$DIRTY" >"$H/.claude/settings.json"
refuse "профіль на HEAD без черги A8" "a8-ctl enqueue" --apply
teardown
rm -f "$p"

setup
jq '.permissions.allow += ["Bash(echo зайве)"]' "$H/.claude/settings.orchestrator.json" >"$T/x" &&
  mv "$T/x" "$H/.claude/settings.orchestrator.json"
refuse "профіль у дереві не як у HEAD" "settings.orchestrator.json змінено" --apply
teardown

setup
echo '# правка' >>"$H/$SELF_REL"
refuse "сам скрипт у дереві не як у HEAD" "$SELF_REL змінено" --apply
teardown

setup
echo "$DIRTY" >"$H/.claude/settings.json"
git -C "$H" switch -q -c feat/x
refuse "гілка не main" "гілка «feat/x»" --apply
teardown

setup
echo "$DIRTY" >"$H/.claude/settings.json"
echo x >"$H/x" && git -C "$H" add x && git -C "$H" commit -qm local
refuse "HEAD попереду origin/main" "HEAD не збігається з origin/main" --apply
teardown

setup
echo "$DIRTY" >"$H/.claude/settings.json"
git -C "$H" worktree add -q "$T/wt" -b wt-x 2>/dev/null
before="$(sums)"
out="$(cd "$T/wt" && bash "$SELF_REL" --apply 2>&1)"
rc=$?
[[ $rc == 2 && "$out" == *"обрізати треба"* ]] && untouched "$before" &&
  ok "відмова: запуск з іншого worktree" || bad "worktree пройшов (rc=$rc): $out"
teardown

setup
echo "$DIRTY" >"$H/.claude/settings.json"
before="$(sums)"
out="$(cd "$H" && TRIM_HART_DIR="$T/elsewhere" bash "$SELF_REL" --apply 2>&1)"
rc=$?
[[ $rc == 2 ]] && untouched "$before" && ok "відмова: дерево — не ~/hart" || bad "не ~/hart пройшов (rc=$rc): $out"
teardown

# Без TRIM_TEST=1 підміни з середовища не діють: дерево — справжній ~/hart, а не тимчасове.
setup
echo "$DIRTY" >"$H/.claude/settings.json"
before="$(sums)"
out="$(cd "$H" && TRIM_TEST= bash "$SELF_REL" --apply 2>&1)"
rc=$?
[[ $rc == 2 && "$out" == *"обрізати треба $HOME/hart"* ]] && untouched "$before" &&
  ok "без TRIM_TEST підміна TRIM_HART_DIR не діє" || bad "TRIM_HART_DIR діє без TRIM_TEST (rc=$rc): $out"
teardown

# GIT_DIR з середовища не вибирає, який репозиторій звіряти.
setup
echo "$DIRTY" >"$H/.claude/settings.json"
git init -q -b main "$T/other" && git -C "$T/other" commit -q --allow-empty -m x
out="$(cd "$H" && GIT_DIR="$T/other/.git" bash "$SELF_REL" --apply 2>&1)"
rc=$?
[[ $rc == 0 ]] && clean_tracked && ok "GIT_DIR із середовища ігнорується" || bad "GIT_DIR змінив поведінку (rc=$rc): $out"
teardown

# Кожен файл, що виконується чи читається далі, звіряється з HEAD.
for f in tools/scripts/install-orchestrator-profile.sh tools/scripts/guard-destructive.sh \
  tools/scripts/log-permission-request.sh; do
  setup
  mkdir -p "$(dirname "$H/$f")" && echo '# v1' >"$H/$f" && git -C "$H" add "$f" &&
    git -C "$H" commit -qm "add $f" && git -C "$H" push -q origin main 2>/dev/null
  echo '# правка' >>"$H/$f"
  refuse "$f у дереві не як у HEAD" "$f змінено" --apply
  teardown
done

# Скрипт, запущений не з власного місця в дереві, — відмова.
setup
cp "$H/$SELF_REL" "$T/copy.sh"
before="$(sums)"
out="$(cd "$H" && bash "$T/copy.sh" --apply 2>&1)"
rc=$?
[[ $rc == 2 && "$out" == *"запущено не"* ]] && untouched "$before" && ok "відмова: копія скрипта поза деревом" ||
  bad "копія поза деревом пройшла (rc=$rc): $out"
teardown

# ─── 5. Невідомий аргумент або два — відмова, нічого не змінено ───────────────
for args in "--force" "--apply --apply" "apply"; do
  setup
  echo "$DIRTY" >"$H/.claude/settings.json"
  # shellcheck disable=SC2086 # аргументи навмисно розбиваються
  refuse "аргументи «$args»" "використання" $args
  teardown
done

# ─── 6. Уже чисто — --apply нічого не копіює й не ламає ───────────────────────
setup
out="$(run --apply)"
rc=$?
[[ $rc == 0 ]] && clean_tracked && [[ -z "$(find "$T/backups" -name 'settings.json.*' 2>/dev/null)" ]] &&
  ok "уже як у git — без копії settings.json, код 0" || bad "чистий стан: rc=$rc — $out"
teardown

# ─── 7. Відсутній, порожній, переформатований файл — теж повертається до git ──
for kind in відсутній порожній переформатований; do
  setup
  case "$kind" in
    відсутній) rm "$H/.claude/settings.json" ;;
    порожній) : >"$H/.claude/settings.json" ;;
    переформатований) printf '{ }\n' >"$H/.claude/settings.json" ;;
  esac
  out="$(run --apply)"
  rc=$?
  [[ $rc == 0 ]] && clean_tracked && ok "$kind settings.json → як у git, код 0" || bad "$kind settings.json: rc=$rc — $out"
  teardown
done

# ─── 8. Проіндексована правка (git add) — індекс теж повертається до HEAD ────────
setup
echo "$DIRTY" >"$H/.claude/settings.json"
git -C "$H" add .claude/settings.json
out="$(run --apply)"
rc=$?
[[ $rc == 0 ]] && clean_tracked && [[ -n "$(find "$T/backups" -name 'settings.json.*.staged.json')" ]] &&
  ok "проіндексована правка: індекс і дерево як у git, проіндексована версія — у копії" ||
  bad "проіндексована правка лишилась (rc=$rc): $(git -C "$H" status --porcelain) — $out"
teardown

# ─── 9. Перевірка після запису справді перевіряє ─────────────────────────────
setup
echo "$DIRTY" >"$H/.claude/settings.json"
out="$(STUB_CHECK_RC=1 run --apply)"
rc=$?
[[ $rc != 0 && "$out" == *"Перевірка не пройшла"* ]] && ok "--check інсталятора впав → код не 0" ||
  bad "провал --check проковтнуто (rc=$rc): $out"
teardown
setup
echo "$DIRTY" >"$H/.claude/settings.json"
out="$(STUB_DIRTY_ON_CHECK=1 run --apply)"
rc=$?
[[ $rc != 0 && "$out" == *"і далі відрізняється"* ]] && ok "settings.json після запису знову не як у git → код не 0" ||
  bad "фінальна звірка з git не спрацювала (rc=$rc): $out"
teardown

# ─── 10. Мутації: кожна гарантія тримається хоч одним тестом ──────────────────
mutate() { # mutate <назва> <було> <стало>
  local m
  m="$(mktemp)"
  python3 - "$SCRIPT" "$m" "$2" "$3" <<'PY' || { bad "мутант «$1»: «було» не знайдено рівно раз"; rm -f "$m"; return; }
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
    mutate 'немає копії' '    install -m 600 "$TRACKED" "$tracked_backup" ||' '    true ||'
    mutate 'черга A8 не перевіряється' '  jq -e --arg r "$r" '"'"'(.permissions.allow // []) | index($r) != null'"'"' <<<"$profile" >/dev/null ||' '  true ||'
    mutate 'змінений код не звіряється' '  [[ -z "$(git -C "$ROOT" status --porcelain -- "$f")" ]] ||' '  true ||'
    mutate 'зайві аргументи' 'if (($# > 1)) || [[' 'if false && [['
    mutate 'не те дерево' '[[ "$(realpath "$ROOT")" == "$(realpath -m "$HART_DIR")" ]] ||' 'true ||'
    mutate 'не main' '[[ "$branch" == main ]] ||' 'true ||'
    mutate 'HEAD ≠ origin/main' '[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse FETCH_HEAD)" ]] ||' 'true ||'
    mutate 'файл «той самий» завжди' '[[ -z "$(git -C "$ROOT" status --porcelain -- "$TRACKED_REL")" ]] && tracked_same=1' 'tracked_same=1'
    mutate 'індекс не скидається' '  git -C "$ROOT" reset -q -- "$TRACKED_REL"' '  :'
    mutate '--check || true' 'bash "$INSTALLER" --check || rc=$?' 'bash "$INSTALLER" --check || true'
    mutate 'немає фінальної звірки з git' '  echo "НЕ ВДАЛОСЯ: .claude/settings.json і далі відрізняється від git" >&2
  rc=1' '  :'
    mutate 'без umask 077' 'umask 077' ':'
    mutate 'показ без deny' 'for k in allow deny ask additionalDirectories; do' 'for k in allow; do'
    mutate 'TRIM_HART_DIR без TRIM_TEST' '  HART_DIR="$HOME/hart"
fi' '  HART_DIR="${TRIM_HART_DIR:-$HOME/hart}"
fi'
    mutate 'GIT_DIR з середовища' 'unset GIT_DIR GIT_WORK_TREE' 'unset GIT_WORK_TREE'
    mutate 'хуки не звіряються' "tools/scripts/guard-destructive.sh \\
  tools/scripts/log-permission-request.sh; do" "; do"
    mutate 'інсталятор не звіряється' 'for f in "$SELF_REL" "$INSTALLER_REL" "$PROFILE_REL"' 'for f in "$SELF_REL" "$PROFILE_REL"'
    mutate 'місце скрипта не звіряється' '[[ "$(realpath "$0")" == "$(realpath "$ROOT/$SELF_REL")" ]] ||' 'true ||'
  }
fi

((fail == 0)) && echo "Усі тести пройдено." || echo "Є провали."
exit "$fail"
