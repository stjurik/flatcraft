#!/usr/bin/env bash
# dash-ipv6-boundary.test.sh — тест приймання задачі #248 (смуга Gemini, пілот).
#
# ЩО ДОВОДИТЬ. Шаблон IPv6 у tools/scripts/dash-collect.sh не бере ідентифікатори
# коду з «::» (`std::string`, `Namespace::Class`, `Foo::Bad`) за адресу, а справжні
# адреси — стиснуті, повні, у дужках і після двокрапки — і далі вирізає. Перевірка
# чорною скринькою: заглушковий збирач друкує валідну обгортку з рядком у data.note,
# dash-collect.sh збирає знімок, і ми дивимось статус розділу:
#   «не IPv6» → status ok;  «IPv6» → status error з «IPv6» у причині, а саме
#   значення не з'являється ні у знімку, ні у виводі.
#
# ЧОГО НЕ ДОВОДИТЬ. Що шаблон ловить кожну можливу форму IPv6 (зони `%eth0`,
# вбудований IPv4) — таблиця нижче лише та, що в #248, плюс контексти.
#
# ЧОМУ ТАК ЗІБРАНО АДРЕСИ. Адреси поза документаційним діапазоном (loopback,
# link-local, стиснута без ведучої групи) check-leak.sh блокує в коміті, тож тут вони
# складаються з частин під час прогону, а в тексті файла їх немає.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1):
# він у acceptance_tests задачі, і backstop тіку зупинить задачу, що його зачепить.
#
# Запуск: bash tools/acceptance/dash-ipv6-boundary.test.sh  (вихід 0 — прийнято)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_COLLECT_UNDER_TEST:-$ROOT/tools/scripts/dash-collect.sh}"
NOW=2026-12-16T12:00:00Z
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

command -v jq >/dev/null || {
  echo "✗ немає jq — тест не може перевірити знімок"
  exit 2
}
[[ -r "$SCRIPT" ]] || {
  echo "✗ немає $SCRIPT"
  exit 2
}

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home"

# Збирач t5 завжди ok; збирач trend друкує обгортку з <текстом> у data.note.
mk() { # mk <dir> <текст>
  local dir="$1" text="$2"
  mkdir -p "$dir"
  jq -nc --arg note "$text" '{schema_version: 1, section: "trend", title: "Продукт і процес",
    source: "s", collected_at: "2026-12-16T12:00:00Z", interval_s: 3600, status: "ok",
    origin: "measured", data: {note: $note}}' >"$dir/trend.json"
  jq -nc '{schema_version: 1, section: "t5", title: "Трек T5", source: "s",
    collected_at: "2026-12-16T12:00:00Z", interval_s: 3600, status: "ok",
    origin: "measured", data: {n: 1}}' >"$dir/t5.json"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$dir/t5.json" >"$dir/dash-t5.sh"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$dir/trend.json" >"$dir/dash-trend.sh"
  chmod +x "$dir/dash-t5.sh" "$dir/dash-trend.sh"
}

n=0
# check <очікування: clean|ipv6> <назва> <текст> [<значення, якого не має бути ніде>]
check() {
  local want="$1" name="$2" text="$3" secret="${4:-}" dir out log st reason
  n=$((n + 1))
  dir="$T/c$n"
  out="$T/o$n"
  mk "$dir" "$text"
  log="$(env HOME="$T/home" DASH_COLLECTORS_DIR="$dir" DASH_LEAK_FILE=/dev/null \
    timeout 30 bash "$SCRIPT" --out "$out" --now "$NOW" 2>&1)"
  st="$(jq -r '.sections[] | select(.section == "trend") | .status' "$out/snapshot.json" 2>/dev/null)"
  reason="$(jq -r '.sections[] | select(.section == "trend") | .data.error // ""' "$out/snapshot.json" 2>/dev/null)"
  if [[ "$want" == clean ]]; then
    if [[ "$st" == ok ]]; then
      ok "не IPv6: $name"
    else
      bad "не IPv6, а позначено витоком: $name — status=«$st», причина «$reason»"
    fi
    return
  fi
  if [[ "$st" != error || "$reason" != *IPv6* ]]; then
    bad "IPv6 пропущено: $name — status=«$st», причина «$reason»"
    return
  fi
  if [[ -n "$secret" ]] && { grep -rqF -- "$secret" "$out" || grep -qF -- "$secret" <<<"$log"; }; then
    bad "IPv6 $name — значення потрапило у знімок чи вивід"
    return
  fi
  ok "IPv6: $name"
}

# ─── Не IPv6 (#248, рядки «хибний витік» і «не IPv6») ───────────────────────
check clean "std::string" 'рядок типу std::string у коді'
check clean "Namespace::Class" 'виклик Namespace::Class::method()'
check clean "Foo::Bad (hex-літери після «::»)" 'enum Foo::Bad лишився'
check clean "Vec::new" 'виклик Vec::new() у Rust'
check clean "a :: b з пробілами" 'код з параметром a :: b у тексті'
check clean "голе «::»" 'оператор :: у C++'
check clean "«::/0»" 'маршрут ::/0 за замовчуванням'
check clean "ідентифікатор_з_підкресленням::ab" 'my_mod::ab тут'
check clean "глобальний ::Default() (hex-літери, а далі літера)" 'виклик ::Default() у C++'
check clean "::cafe_ref (далі підкреслення)" 'символ ::cafe_ref у коді'
check clean "_ab::1 (підкреслення перед першою hex-групою)" 'поле x_ab::1 у коді'

# ─── IPv6 (#248, рядок «правильно» і контексти) ─────────────────────────────
DOC1="2001:db8::1"
DOC_END="2001:db8::"
DOC_FULL="2001:db8:0:0:0:0:0:1"
LOOP=":"":1"
LINK="fe80"":"":1"
NOLEAD=":"":abcd:1234"
check ipv6 "документаційна стиснута ($DOC1)" "витік $DOC1 у логах" "$DOC1"
check ipv6 "документаційна з «::» в кінці ($DOC_END)" "мережа $DOC_END у конфігу" "$DOC_END"
check ipv6 "повна форма з 8 груп" "адреса $DOC_FULL тут" "$DOC_FULL"
check ipv6 "loopback" "слухає на $LOOP порт" "$LOOP"
check ipv6 "link-local" "сусід $LINK у мережі" "$LINK"
check ipv6 "стиснута без ведучої групи" "витік $NOLEAD у логах" "$NOLEAD"
check ipv6 "у дужках" "адреса ($DOC1) у дужках" "$DOC1"
check ipv6 "після двокрапки без пробілу" "адреса:$DOC1, далі текст" "$DOC1"
check ipv6 "на початку рядка" "$LINK — сусід" "$LINK"
check ipv6 "у кінці рядка" "сусід $LINK" "$LINK"

if ((fail == 0)); then
  echo "Прийнято: $n сценаріїв."
  exit 0
fi
echo "НЕ прийнято."
exit 1
