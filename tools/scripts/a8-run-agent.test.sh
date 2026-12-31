#!/usr/bin/env bash
# a8-run-agent.test.sh — доказ, що креденшали двох виконавців не перетинаються
# (PR-B #262, orchestrator-autonomy.md §8): у контейнері agy немає токена Claude,
# у контейнері Claude немає креденшалів Google.
#
# ЧОМУ ОКРЕМИЙ ТЕСТ. a8-tick.test.sh підміняє обгортку заглушкою: справжній шаблон
# a8-run-agent там не виконується жодного разу (шапка інваріанта 6 у
# check-ansible-a8.sh). А саме обгортка вирішує, що змонтувати і що передати в
# контейнер. Тут виконується СПРАВЖНІЙ шаблон, відрендерений підстановками, а
# підмінено лише `docker` (друкує свої аргументи) і `a8-guard`.
#
# Чого НЕ доводить: що docker справді монтує так, як написано в аргументах, і
# що agy в контейнері бачить свою теку. Це живий вимір V26 у verify.yml.
#
# Мутації в кінці: ламаємо шаблон по одному місцю — набір мусить почервоніти.
#
# Запуск: tools/scripts/a8-run-agent.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TPL_REPO="$HERE/../../infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
TPL="${A8_RUNNER_UNDER_TEST:-$TPL_REPO}"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
fail=0
say() { [[ -z "${QUIET:-}" ]] && echo "$@"; return 0; }
ok() { say "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

# Спільний container-home і тека задачі gemini — справжні теки: обгортка звіряє
# їх через realpath і відмовляє на симлінку.
CH="$ROOT/chome"
LANE="$ROOT/lane-home"
AGYBIN="/usr/local/bin/agy"
mkdir -p "$ROOT/etc" "$ROOT/bin" "$ROOT/repo" "$ROOT/wt" "$ROOT/agy-home" "$CH" "$LANE"
# Головний клон з .git/config і .git/hooks: без них обгортка відмовляє ще до
# docker (#276), і жоден сценарій нижче не дійшов би до вибору виконавця.
git init -q "$ROOT/repo"
: >"$ROOT/etc/a8.env"
# a8-guard: код зі змінної GUARD_RC (за замовчуванням 0 — запобіжники мовчать).
cat >"$ROOT/bin/a8-guard" <<'STUB'
#!/usr/bin/env bash
exit "${GUARD_RC:-0}"
STUB
# docker: кожен аргумент — окремим рядком, плюс маркер виклику.
cat >"$ROOT/bin/docker" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$ROOT/docker-args"
STUB
chmod +x "$ROOT/bin/a8-guard" "$ROOT/bin/docker"

# Рендер — лише підстановки, яких вистачає цьому шаблону. Будь-яка невідрендерена
# {{ … }} — помилка тесту, а не тиха порожнеча.
sed -e "s|{{ ansible_managed }}|test render|" \
  -e "s|{{ a8_config_dir }}|$ROOT/etc|g" \
  -e "s|{{ a8_repo_dir }}|$ROOT/repo|g" \
  -e "s/{{ a8_ro_paths | join(' ') }}/infra\/ansible .github/g" \
  -e "s|{{ a8_container_uid }}|1002|g" -e "s|{{ a8_container_gid }}|1002|g" \
  -e "s|{{ a8_container_home }}|$CH|g" \
  -e "s|{{ a8_python_version }}|3.12|g" \
  -e "s|{{ a8_git_author_name }}|a|g" -e "s|{{ a8_git_author_email }}|a@a|g" \
  -e "s|{{ a8_container_image }}|hart-agent:test|g" \
  -e "s|{{ a8_agy_bin }}|$AGYBIN|g" \
  -e "s|{{ a8_egress_hosts_file }}|$ROOT/egress-hosts|g" \
  -e "s/{{ a8_agy_extra_ro_paths | join(' ') }}/\/opt\/agy-lib/g" \
  -e "s|/usr/local/bin/a8-guard|$ROOT/bin/a8-guard|g" \
  "$TPL" >"$ROOT/a8-run-agent"
if grep -q '{{' "$ROOT/a8-run-agent"; then
  bad "у шаблоні лишились невідрендерені місця: $(grep -o '{{[^}]*}}' "$ROOT/a8-run-agent" | sort -u | tr '\n' ' ')"
fi

# run [ЗМІННА=значення…] — обгортка з чистим середовищем, крім заданого.
# Повертає код обгортки; аргументи docker — у $ROOT/docker-args (немає файла —
# docker не викликано).
run() {
  rm -f "$ROOT/docker-args"
  env -i PATH="$ROOT/bin:/usr/bin:/bin" "$@" bash "$ROOT/a8-run-agent" "${RUN_WT:-$ROOT/wt}" agy -p x >"$ROOT/out" 2>&1
}
has_arg() { grep -qxF -- "$1" "$ROOT/docker-args" 2>/dev/null; }
mentions() { grep -qF -- "$1" "$ROOT/docker-args" 2>/dev/null; }

# 1. Claude з токеном — токен передається ІМЕНЕМ, теки agy і самого agy немає.
rc=0
run A8_EXECUTOR=claude CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
if ((rc == 0)) && has_arg CLAUDE_CODE_OAUTH_TOKEN && ! mentions tok; then
  ok "claude: токен передано іменем (-e CLAUDE_CODE_OAUTH_TOKEN), значення в аргументах немає"
else
  bad "claude: токен (rc=$rc): $(tr '\n' ' ' <"$ROOT/docker-args" 2>/dev/null)"
fi
if [[ ! -e "$ROOT/docker-args" ]] || mentions .gemini || mentions "$AGYBIN" || mentions /opt/agy-lib; then
  bad "claude: у контейнері є тека agy або сам agy: $(tr '\n' ' ' <"$ROOT/docker-args")"
else
  ok "claude: ні теки налаштувань agy, ні agy, ні його бібліотек у контейнері"
fi

# 1а. Закріплені адреси egress: кожен правильний рядок — --add-host, решта пропущена, і
# зіпсований останній рядок контейнера не валить. Файла немає чи він симлінк — без закріплень.
printf '%s\n' 'oauth2.googleapis.com 192.0.2.10' 'oauth2.googleapis.com 192.0.2.11' 'pypi.org 192.0.2.20' \
  'a.example 192.0.2.30 зайве' '--privileged 192.0.2.31' 'a:b 192.0.2.32' 'c.example 192.0.2.33x' 'b.example не-адреса' >"$ROOT/egress-hosts"
for who in claude gemini; do
  rc=0
  run A8_EXECUTOR=$who $([[ $who == gemini ]] && echo "A8_AGY_HOME=$ROOT/agy-home A8_HOME_SRC=$LANE") || rc=$?
  got="$(grep -xA1 -- --add-host "$ROOT/docker-args" 2>/dev/null | grep -vxE -- '--add-host|--' | tr '\n' ' ')"
  [[ $rc == 0 && "$got" == "oauth2.googleapis.com:192.0.2.10 oauth2.googleapis.com:192.0.2.11 pypi.org:192.0.2.20 " ]] &&
    ok "$who: дозволені адреси закріплено через --add-host, зіпсовані рядки пропущено" ||
    bad "$who: закріплення (rc=$rc): $got"
done
mv "$ROOT/egress-hosts" "$ROOT/egress-real" && ln -s "$ROOT/egress-real" "$ROOT/egress-hosts"
rc=0
run A8_EXECUTOR=claude || rc=$?
((rc == 0)) && ! has_arg --add-host && ok "файл закріплень — симлінк → не читаємо" || bad "симлінк закріплень прочитано (rc=$rc)"
rm -f "$ROOT/egress-hosts"
mkdir "$ROOT/egress-hosts"
rc=0
run A8_EXECUTOR=claude || rc=$?
((rc == 0)) && ! has_arg --add-host && ok "на місці файла закріплень тека → контейнер стартує без них" || bad "тека замість файла закріплень: rc=$rc"
rmdir "$ROOT/egress-hosts"
# Root прочитає й 0000, тож під root цей випадок нічого не доводить.
if ((EUID != 0)); then
  echo 'pypi.org 192.0.2.20' >"$ROOT/egress-hosts" && chmod 0000 "$ROOT/egress-hosts"
  rc=0
  run A8_EXECUTOR=claude || rc=$?
  ((rc == 0)) && ! has_arg --add-host && ok "файл закріплень нечитабельний → контейнер стартує без них" ||
    bad "нечитабельний файл закріплень: rc=$rc"
  rm -f "$ROOT/egress-hosts"
fi
rc=0
run A8_EXECUTOR=claude || rc=$?
((rc == 0)) && ! has_arg --add-host && ok "файла закріплень немає → контейнер стартує без них" || bad "без файла закріплень: rc=$rc"

# 2. Без A8_EXECUTOR — це claude, як до смуги.
rc=0
run CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
((rc == 0)) && has_arg CLAUDE_CODE_OAUTH_TOKEN && ! mentions .gemini &&
  ok "без A8_EXECUTOR → claude, як до смуги" || bad "без A8_EXECUTOR (rc=$rc)"

# 3. Claude, а в середовищі випадково є A8_AGY_HOME — креденшали Google однаково
# не монтуються: вирішує виконавець, а не наявність змінної.
rc=0
run A8_EXECUTOR=claude A8_AGY_HOME="$ROOT/agy-home" || rc=$?
((rc == 0)) && ! mentions "$ROOT/agy-home" &&
  ok "claude з A8_AGY_HOME у середовищі — теку agy однаково не змонтовано" ||
  bad "claude змонтував теку agy (rc=$rc): $(tr '\n' ' ' <"$ROOT/docker-args" 2>/dev/null)"

# 4. Gemini — тека agy на $HOME/.gemini, agy лише для читання, токена Claude немає.
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" || rc=$?
if ((rc == 0)) && has_arg "$ROOT/agy-home:$CH/.gemini" && has_arg "$AGYBIN:/usr/local/bin/agy:ro" &&
  has_arg "/opt/agy-lib:/opt/agy-lib:ro"; then
  ok "gemini: тека agy на \$HOME/.gemini, agy і його бібліотеки — лише читання"
else
  bad "gemini: монтування (rc=$rc): $(tr '\n' ' ' <"$ROOT/docker-args" 2>/dev/null) $(cat "$ROOT/out")"
fi
if [[ ! -e "$ROOT/docker-args" ]] || mentions CLAUDE_CODE_OAUTH_TOKEN; then
  bad "gemini: docker не викликано або в контейнер іде CLAUDE_CODE_OAUTH_TOKEN"
else
  ok "gemini: CLAUDE_CODE_OAUTH_TOKEN у контейнер не йде"
fi

# 5. Gemini, а токен Claude у середовищі є → відмова, контейнер не стартує.
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] && grep -q CLAUDE_CODE_OAUTH_TOKEN "$ROOT/out" &&
  ok "gemini з токеном Claude у середовищі → відмова (2), docker не викликано" ||
  bad "gemini з токеном Claude: rc=$rc, docker $([[ -e "$ROOT/docker-args" ]] && echo викликано || echo ні)"

# 6. Gemini без теки налаштувань → відмова: agy без профілю «виконавець» —
# це agy з профілем, який лежить на хості (рецензент або ширший).
rc=0
run A8_EXECUTOR=gemini A8_HOME_SRC="$LANE" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] && grep -q 'без теки налаштувань agy' "$ROOT/out" &&
  ok "gemini без A8_AGY_HOME → відмова (2), docker не викликано" || bad "gemini без A8_AGY_HOME: rc=$rc"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/none" A8_HOME_SRC="$LANE" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] && grep -q 'без теки налаштувань agy' "$ROOT/out" &&
  ok "gemini з A8_AGY_HOME на неіснуючу теку → відмова (2)" || bad "gemini з неіснуючою текою: rc=$rc"

# 7. Невідомий виконавець → відмова, а не «мабуть, claude».
rc=0
run A8_EXECUTOR=codex CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "невідомий виконавець → відмова (2), docker не викликано" || bad "невідомий виконавець: rc=$rc"

# 8. Kill switch в обгортці — як і раніше, код запобіжника, контейнер не стартує.
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" GUARD_RC=10 || rc=$?
((rc == 10)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "STOP → 10 і для gemini, контейнер не стартує" || bad "STOP для gemini: rc=$rc"

# 9–13. $HOME контейнера (рецензії Argon №1, Sonnet №1, PR #277): спільний
# container-home — лише смузі Claude; gemini — лише зі своєю текою задачі; токен
# Claude — лише зі спільним.
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" || rc=$?
((rc == 0)) && has_arg "$LANE:$CH" && ! has_arg "$CH:$CH" &&
  ok "gemini: \$HOME контейнера — тека задачі, спільний container-home не змонтовано" ||
  bad "gemini home (rc=$rc): $(tr '\n' ' ' <"$ROOT/docker-args" 2>/dev/null)"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] && grep -q 'спільним container-home' "$ROOT/out" &&
  ok "gemini без своєї теки (спільний container-home) → відмова (2), docker не викликано" ||
  bad "gemini зі спільним home: rc=$rc $(cat "$ROOT/out")"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$CH/" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "gemini з A8_HOME_SRC = спільний container-home (інше написання) → відмова (2)" || bad "gemini з A8_HOME_SRC=CH/: rc=$rc"
ln -s "$LANE" "$ROOT/lane-link"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$ROOT/lane-link" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_HOME_SRC — симлінк → відмова (2)" || bad "A8_HOME_SRC симлінк: rc=$rc"
rc=0
run A8_EXECUTOR=claude CLAUDE_CODE_OAUTH_TOKEN=tok A8_HOME_SRC="$LANE" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "токен Claude з текою задачі gemini → відмова (2), docker не викликано" || bad "claude+токен з LANE: rc=$rc"
# Контрольна сума lefthook (пілот #248, 20.12): на запис — рівно файл задачі
# поверх .git/info/lefthook.checksum, а не .git чи .git/info.
mkdir -p "$ROOT/repo/.git/info" "$ROOT/lhs"
LHDST="$ROOT/repo/.git/info/lefthook.checksum"
: >"$LHDST"
: >"$ROOT/lhs/sum"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 0)) && has_arg "$ROOT/lhs/sum:$LHDST" && has_arg "$ROOT/repo/.git:$ROOT/repo/.git:ro" &&
  ! mentions "$ROOT/repo/.git/info:" &&
  ok "gemini: контрольна сума lefthook — файлом задачі поверх .git/info/lefthook.checksum, .git лишається для читання" ||
  bad "gemini lefthook.checksum (rc=$rc): $(grep -F lefthook "$ROOT/docker-args" 2>/dev/null) $(cat "$ROOT/out")"
ln -s "$ROOT/lhs/sum" "$ROOT/lhs/link"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/link" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_LH_SUM — симлінк → відмова (2)" || bad "A8_LH_SUM симлінк: rc=$rc"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/none" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_LH_SUM — файла немає → відмова (2)" || bad "A8_LH_SUM немає: rc=$rc"
mv "$LHDST" "$ROOT/lhs/dst-real"
ln -s "$ROOT/lhs/dst-real" "$LHDST"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "ціль .git/info/lefthook.checksum — симлінк → відмова (2)" || bad "ціль-симлінк: rc=$rc"
rm -f "$LHDST"
mv "$ROOT/lhs/dst-real" "$LHDST"
mv "$ROOT/repo/.git/info" "$ROOT/lhs/info-real"
ln -s "$ROOT/lhs/info-real" "$ROOT/repo/.git/info"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok ".git/info — симлінк на теку зі справжнім файлом → відмова (2)" || bad ".git/info-симлінк: rc=$rc"
rm -f "$ROOT/repo/.git/info"
mv "$ROOT/lhs/info-real" "$ROOT/repo/.git/info"
rm -f "$LHDST"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "цілі .git/info/lefthook.checksum немає → відмова (2), а не порожнє монтування" || bad "ціль відсутня: rc=$rc"
: >"$LHDST"
rc=0
run A8_EXECUTOR=claude CLAUDE_CODE_OAUTH_TOKEN=tok A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 0)) && ! mentions "$ROOT/lhs/sum" &&
  ok "смуга Claude (спільний \$HOME, .git на запис) — файл задачі не монтується" || bad "claude з A8_LH_SUM (rc=$rc)"
rc=0
run A8_EXECUTOR=claude A8_HOME_SRC="$LANE" A8_LH_SUM="$ROOT/lhs/sum" || rc=$?
((rc == 0)) && has_arg "$ROOT/lhs/sum:$LHDST" && has_arg "$ROOT/repo/.git:$ROOT/repo/.git:ro" &&
  ok "залежності, хук, оракул задачі gemini (без токена) — теж з файлом контрольної суми задачі" ||
  bad "залежності gemini з A8_LH_SUM (rc=$rc)"
rc=0
run A8_EXECUTOR=claude A8_HOME_SRC="$LANE" || rc=$?
((rc == 0)) && has_arg "$LANE:$CH" && ! mentions CLAUDE_CODE_OAUTH_TOKEN &&
  ok "claude без токена (залежності, оракул задачі gemini) — з текою задачі" || bad "claude без токена з LANE: rc=$rc"
rc=0
run A8_EXECUTOR=claude CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
((rc == 0)) && has_arg "$CH:$CH" &&
  ok "claude з токеном — спільний container-home, як і був" || bad "claude спільний home: rc=$rc"

# 14–17. Головний клон (повторний і третій погляди Sonnet на безпеку, PR #277;
# рішення yurii 2026-11-25, варіант A): задача зі своїм $HOME бачить і робоче
# дерево, і .git головного клону лише для читання, не має його node_modules/.bin
# у PATH; на запис — лише своя адмінка worktree і своє сховище об'єктів. Смуга
# Claude — як і була.
mkdir -p "$ROOT/repo/.git/worktrees/wt" "$ROOT/obj/objects"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" || rc=$?
((rc == 0)) && has_arg "$ROOT/repo:$ROOT/repo:ro" && ! has_arg "$ROOT/repo:$ROOT/repo" &&
  has_arg "$ROOT/repo/.git:$ROOT/repo/.git:ro" && ! has_arg "$ROOT/repo/.git:$ROOT/repo/.git" &&
  has_arg "$ROOT/repo/.git/worktrees:$ROOT/repo/.git/worktrees:ro" &&
  ok "gemini: головний клон і його .git (з адмінками worktree) — лише для читання" ||
  bad "gemini repo (rc=$rc): $(grep -F "$ROOT/repo" "$ROOT/docker-args" 2>/dev/null | tr '\n' ' ')"
((rc == 0)) && has_arg "PATH=$ROOT/wt/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" &&
  ok "gemini: у PATH лише node_modules/.bin свого worktree, без головного клону" ||
  bad "gemini PATH: $(grep '^PATH=' "$ROOT/docker-args" 2>/dev/null)"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" \
  A8_WT_ADMIN="$ROOT/repo/.git/worktrees/wt" A8_OBJ_DIR="$ROOT/obj/objects" || rc=$?
((rc == 0)) && has_arg "$ROOT/repo/.git/worktrees/wt:$ROOT/repo/.git/worktrees/wt" &&
  has_arg "$ROOT/obj/objects:$ROOT/obj/objects" && has_arg "GIT_OBJECT_DIRECTORY=$ROOT/obj/objects" &&
  has_arg "GIT_ALTERNATE_OBJECT_DIRECTORIES=$ROOT/repo/.git/objects" &&
  ok "gemini: на запис — лише своя адмінка worktree і своє сховище об'єктів (GIT_OBJECT_DIRECTORY)" ||
  bad "gemini admin/obj (rc=$rc): $(tr '\n' ' ' <"$ROOT/docker-args" 2>/dev/null) $(cat "$ROOT/out")"
for badadm in "$ROOT/repo/.git" "$ROOT/repo/.git/worktrees" "$ROOT/elsewhere/worktrees/wt" "$ROOT/repo/.git/worktrees/.."; do
  rc=0
  run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_WT_ADMIN="$badadm" || rc=$?
  ((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
    ok "A8_WT_ADMIN=${badadm#"$ROOT"/} — не адмінка в .git/worktrees/ → відмова (2)" || bad "A8_WT_ADMIN=$badadm: rc=$rc"
done
ln -s "$ROOT/repo/.git" "$ROOT/repo/.git/worktrees/evil"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_WT_ADMIN="$ROOT/repo/.git/worktrees/evil" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_WT_ADMIN — симлінк (на весь .git) → відмова (2)" || bad "A8_WT_ADMIN симлінк: rc=$rc"
rm -f "$ROOT/repo/.git/worktrees/evil"
ln -s "$ROOT/obj/objects" "$ROOT/obj-link"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" A8_OBJ_DIR="$ROOT/obj-link" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_OBJ_DIR — симлінк → відмова (2)" || bad "A8_OBJ_DIR симлінк: rc=$rc"
rc=0
run A8_EXECUTOR=claude A8_HOME_SRC="$LANE" || rc=$?
((rc == 0)) && has_arg "$ROOT/repo:$ROOT/repo:ro" && ! mentions "$ROOT/repo/node_modules/.bin" &&
  ok "claude без токена з текою задачі gemini (оракул, залежності) — так само: клон лише для читання" ||
  bad "claude з LANE repo (rc=$rc)"
rc=0
run A8_EXECUTOR=claude CLAUDE_CODE_OAUTH_TOKEN=tok || rc=$?
((rc == 0)) && has_arg "$ROOT/repo:$ROOT/repo" && mentions "$ROOT/repo/node_modules/.bin" &&
  has_arg "$ROOT/repo/.git:$ROOT/repo/.git" && has_arg "$ROOT/repo/.git/worktrees:$ROOT/repo/.git/worktrees" &&
  ! mentions GIT_OBJECT_DIRECTORY &&
  ok "смуга Claude — головний клон і .git на запис, його node_modules/.bin у PATH, як і були" ||
  bad "claude repo (rc=$rc)"
rc=0
RUN_WT="$ROOT/repo" run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-home" A8_HOME_SRC="$LANE" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "задача зі своїм \$HOME, а worktree — головний клон → відмова (2)" || bad "worktree=репо: rc=$rc"
ln -s "$ROOT/agy-home" "$ROOT/agy-link"
rc=0
run A8_EXECUTOR=gemini A8_AGY_HOME="$ROOT/agy-link" A8_HOME_SRC="$LANE" || rc=$?
((rc == 2)) && [[ ! -e "$ROOT/docker-args" ]] &&
  ok "A8_AGY_HOME — симлінк → відмова (2)" || bad "A8_AGY_HOME симлінк: rc=$rc"

if [[ -z "${A8_RUNNER_UNDER_TEST:-}" && "$fail" -ne 0 ]]; then
  echo "✗ мутації НЕ ганялись: базовий набір червоний (на червоному базисі кожен мутант «вбитий»)."
elif [[ -z "${A8_RUNNER_UNDER_TEST:-}" ]]; then
  mutate() { # mutate <назва> <perl-вираз>
    local m="$ROOT/mutant.j2"
    perl -0pe "$2" "$TPL_REPO" >"$m"
    if cmp -s "$m" "$TPL_REPO"; then
      bad "мутація «$1» нічого не змінила — вираз застарів"
      return
    fi
    if QUIET=1 A8_RUNNER_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» ВИЖИЛА — набір зелений на зламаній обгортці"
    else
      ok "мутація «$1» убита"
    fi
  }
  # «Передати токен, якщо він є» в гілці gemini — мутант-двійник: токен у
  # середовищі там і так дає відмову. Тому ламаємо інакше — `-e` без умови.
  mutate "закріплені адреси не передаються" 's/OPT_ARGS\+=\(--add-host "\$name:\$ip"\)/:/'
  mutate "закріплення: рядок із зайвим полем" 's/\[\[ -z "\$rest" && /[[ /'
  mutate "закріплення: адреса без перевірки" 's/ && "\$ip" =~ \S+ \]\]/ ]]/'
  mutate "закріплення: ім'я без перевірки" 's/ && "\$name" =~ \S+ &&/ \&\&/'
  ((EUID == 0)) || mutate "закріплення: читабельність не перевірено" 's/ && -r "\$HOSTS_FILE"//'
  mutate "закріплення: симлінк прийнято" 's/ && ! -L "\$HOSTS_FILE"//'
  mutate "gemini передає -e CLAUDE_CODE_OAUTH_TOKEN" \
    's/(    OPT_ARGS\+=\(-v "\$A8_AGY_HOME)/    OPT_ARGS+=(-e CLAUDE_CODE_OAUTH_TOKEN)\n$1/'
  mutate "gemini не відмовляє на токені Claude" \
    's/(    if \[\[ -n "\$\{CLAUDE_CODE_OAUTH_TOKEN:-\}" \]\]; then\n.*?\n)      exit 2\n/$1/s'
  mutate "тека agy монтується і для claude" \
    's/(case "\$\{A8_EXECUTOR:-claude\}" in\n)/[[ -n "\${A8_AGY_HOME:-}" ]] \&\& OPT_ARGS+=(-v "\$A8_AGY_HOME:{{ a8_container_home }}\/.gemini")\n$1/'
  mutate "невідомий виконавець = claude" 's/  claude\)\n/  claude | *)\n/'
  mutate "agy з хоста на запис" 's/:\/usr\/local\/bin\/agy:ro/:\/usr\/local\/bin\/agy/'
  mutate "gemini без перевірки теки налаштувань" 's/ \|\| ! -d "\$A8_AGY_HOME"//; s/-z "\$\{A8_AGY_HOME:-\}" \|\| //'
  mutate "бібліотеки agy на запис" 's/OPT_ARGS\+=\(-v "\$p:\$p:ro"\)/OPT_ARGS+=(-v "\$p:\$p")/'
  mutate "gemini зі спільним container-home" 's/    if \(\(shared_home\)\); then\n/    if false; then\n/'
  mutate "\$HOME контейнера завжди спільний" 's/  -v "\$HOME_SRC:\{\{ a8_container_home \}\}"/  -v "{{ a8_container_home }}:{{ a8_container_home }}"/'
  mutate "токен Claude з текою задачі gemini" 's/      if \(\(!shared_home\)\); then/      if false; then/'
  mutate "A8_HOME_SRC-симлінк прийнято" 's/\[\[ -L "\$A8_HOME_SRC" \|\| ! -d/[[ ! -d/'
  mutate ".git на запис і для задачі gemini" 's/      "\$GITDIR:\$GITDIR"\) GIT_RW\+=\("\$GITDIR:\$GITDIR:ro"\) ;;/      "\$GITDIR:\$GITDIR") GIT_RW+=("\$GITDIR:\$GITDIR") ;;/'
  mutate "адмінки worktree на запис і для задачі gemini" 's/GIT_RW\+=\("\$GITDIR\/worktrees:\$GITDIR\/worktrees:ro"\)/GIT_RW+=("\$GITDIR\/worktrees:\$GITDIR\/worktrees")/'
  mutate "A8_WT_ADMIN поза .git/worktrees прийнято" 's/    if \[\[ "\$\{A8_WT_ADMIN%\/\*\}" != "\$GITDIR\/worktrees" \|\| /    if [[ /'
  mutate "A8_WT_ADMIN-симлінк прийнято" 's/      -L "\$A8_WT_ADMIN" \|\| ! -d "\$A8_WT_ADMIN"/      ! -d "\$A8_WT_ADMIN"/'
  mutate "сховище задачі без GIT_OBJECT_DIRECTORY" 's/ -e GIT_OBJECT_DIRECTORY="\$A8_OBJ_DIR"\n/\n/'
  mutate "контрольну суму lefthook не змонтовано" 's/    OPT_ARGS\+=\(-v "\$A8_LH_SUM:\$lh_dst"\)\n//'
  mutate "A8_LH_SUM-симлінк прийнято" 's/\[\[ -L "\$A8_LH_SUM" \|\| /[[ /'
  mutate "ціль lefthook.checksum-симлінк прийнято" 's/ -L "\$lh_dst" \|\|//'
  mutate ".git/info-симлінк прийнято" 's/ -L "\$GITDIR\/info" \|\|//'
  mutate "відсутню ціль lefthook.checksum прийнято" 's/ \|\| ! -f "\$lh_dst" \]\]/ ]]/'
  mutate ".git/info на запис замість одного файла" 's/OPT_ARGS\+=\(-v "\$A8_LH_SUM:\$lh_dst"\)/OPT_ARGS+=(-v "\$A8_LH_SUM:\$lh_dst" -v "\$GITDIR\/info:\$GITDIR\/info")/'
  mutate "головний клон на запис і для задачі gemini" 's/  REPO_RO=":ro"\n//'
  mutate "node_modules/.bin головного клону в PATH задачі gemini" 's/  CPATH="\$WORKTREE\/node_modules\/.bin:\/usr\/local\/sbin/  CPATH="\$WORKTREE\/node_modules\/.bin:{{ a8_repo_dir }}\/node_modules\/.bin:\/usr\/local\/sbin/'
  mutate "worktree = головний клон прийнято" 's/(    echo "a8-run-agent: worktree задачі зі своїм[^\n]*\n)    exit 2\n/$1/'
  mutate "A8_AGY_HOME-симлінк прийнято" 's/ \|\| -L "\$A8_AGY_HOME" \]\]/ ]]/'
  mutate "спільність home за рядком, не за realpath" 's/\[\[ "\$\(realpath -m -- "\$HOME_SRC"\)" == "\$\(realpath -m -- "\{\{ a8_container_home \}\}"\)" \]\]/[[ "\$HOME_SRC" == "{{ a8_container_home }}" ]]/'
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
say "Усі тести пройдено."
exit 0
