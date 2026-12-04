#!/usr/bin/env bash
# agy-stats-summary.test.sh — доказ, що поріг довіри agy рахується окремо для
# кожної моделі і саме так, як записано в orchestrator-autonomy.md §3.
#
# Що СПРАВЖНЄ: сам agy-stats-summary.sh. Що ПІДМІНЕНО: журнал — тут фікстура,
# у якій свідомо зібрано всі пастки справжнього agy-stats.md: `\|` усередині
# клітинки (на ньому 2026-09-23 розбився ручний підрахунок — колонки зсунулись),
# виклики до початку вікна, виклики з позначкою «не зараховано».
#
# Тека журналу (файл на PR, рішення yurii 2026-10-11, #228) — розділ «Архів і тека»:
# кожна фікстура там лежить у власному каталозі, бо тека — це agy-stats/ ПОРУЧ з архівом.
#
# Запуск: tools/scripts/agy-stats-summary.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${AGY_STATS_SUMMARY_UNDER_TEST:-$HERE/agy-stats-summary.sh}"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${AGY_STATS_SUMMARY_UNDER_TEST:-}" ]] || exit 1
}

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# Колонки як у справжньому журналі: дата | задача | модель | результат |
# вердикт | кейси | вигадки.
cat >"$T/stats.md" <<'MD'
# фікстура

| Дата       | Задача | Модель agy | Результат | Вердикт | Кейси | Вигадки |
| ---------- | ------ | ---------- | --------- | ------- | ----- | ------- |
| 2026-09-01 | до вікна | Model A | ok | так | 1/0 | **5** — до вікна, не рахується |
| 2026-09-16 | a1 | Model A | ok | так | 1/0 | **0** — чисто |
| 2026-09-17 | a2 `tail \| grep` у тексті | Model A | ok | так | 1/0 | **2** — дві вигадки |
| 2026-09-18 | a3 | Model A | timeout | n-a | n/a | **0** — **У вікно OQ-35 не зараховано** |
| 2026-09-19 | b1 | Model B | ok | так | 1/0 | **1** — одна |
| 2026-09-20 | b2 | Model B | ok | так | 1/0 | **3** — три |
MD

out="$(bash "$SCRIPT" "$T/stats.md" 2>&1)"
rc=$?
row() { grep -F "| $1 |" <<<"$out" | head -1; }

if ((rc == 0)); then ok "скрипт завершується з кодом 0"; else bad "скрипт впав (rc=$rc): $out"; fi

# Model A: у вікні 2 (a1, a2); a3 «не зараховано», запис до вікна — теж ні.
# З вигадками 1 з 2 → 50%, вигадок 2.
a="$(row 'Model A')"
if [[ "$a" == *"| 2 | 1 | 50% | 2 |"* ]]; then
  ok "Model A: 2 у вікні, 1 з вигадками, 50%, 2 вигадки — \`\\|\` у клітинці не зсунув колонки"
else
  bad "Model A порахована неправильно: '$a'"
fi

# Model B: 2 у вікні, обидва з вигадками → 100%, 4 вигадки.
b="$(row 'Model B')"
if [[ "$b" == *"| 2 | 2 | 100% | 4 |"* ]]; then
  ok "Model B: 2 у вікні, 2 з вигадками, 100%, 4 вигадки"
else
  bad "Model B порахована неправильно: '$b'"
fi

# Моделі, якої немає в журналі, у виводі бути не може — інакше таблиця
# вигадує дані сама.
if ! grep -qF 'Model C' <<<"$out"; then
  ok "у виводі лише моделі з журналу"
else
  bad "у виводі з'явилась модель, якої в журналі немає"
fi

# Вердикт порогу: до 10 викликів у вікні — рано судити; на 10+ — межа 50%.
{
  head -4 "$T/stats.md"
  for i in $(seq 10 19); do echo "| 2026-10-$i | c$i | Model C | ok | так | 1/0 | **$((i < 15 ? 1 : 0))** — x |"; done
  for i in $(seq 10 19); do echo "| 2026-10-$i | d$i | Model D | ok | так | 1/0 | **$((i < 16 ? 1 : 0))** — x |"; done
} >"$T/full.md"
full="$(bash "$SCRIPT" "$T/full.md" 2>&1)"
c="$(grep -F '| Model C |' <<<"$full")"
d="$(grep -F '| Model D |' <<<"$full")"
if [[ "$c" == *"| 10 | 5 | 50% |"* && "$c" == *"іде з ролі Рев'юера"* ]]; then
  ok "10 викликів і рівно 50% → модель іде з ролі Рев'юера (межа не «нижче 50%»)"
else
  bad "Model C (10 викликів, 50%) — вердикт неправильний: '$c'"
fi
if [[ "$d" == *"| 10 | 6 | 60% |"* && "$d" == *"іде з ролі Рев'юера"* ]]; then
  ok "10 викликів і 60% → іде з ролі Рев'юера"
else
  bad "Model D (10 викликів, 60%) — вердикт неправильний: '$d'"
fi
if [[ "$a" == *"рано"* ]]; then
  ok "менше 10 викликів у вікні → «рано судити»"
else
  bad "Model A (2 виклики) має вердикт «рано судити»: '$a'"
fi

# Іспит «з нуля» для окремої моделі (рішення yurii 2026-12-02, Neon): виклики до її власної
# дати старту — у «усього», але не у вікні; інші моделі — від спільної дати.
{
  head -4 "$T/stats.md"
  echo "| 2026-11-20 | g1 тінь | Model G | ok | так | 1/0 | **1** — до старту G |"
  echo "| 2026-11-21 | g2 тінь | Model G | ok | так | 1/0 | **1** — до старту G |"
  echo "| 2026-12-02 | g3 | Model G | ok | так | 1/0 | **0** — чисто |"
  echo "| 2026-11-20 | h1 | Model H | ok | так | 1/0 | **1** — у спільному вікні |"
} >"$T/permodel.md"
pm="$(AGY_MODEL_WINDOW_STARTS='Model G=2026-12-02' bash "$SCRIPT" "$T/permodel.md" 2>&1)"
g="$(grep -F '| Model G |' <<<"$pm")"
h="$(grep -F '| Model H |' <<<"$pm")"
if [[ "$g" == *"| Model G | 3 | 1 | 0 | 0% | 0 |"* && "$h" == *"| Model H | 1 | 1 | 1 | 100% | 1 |"* ]]; then
  ok "власна дата старту моделі: G рахується з 2026-12-02 (1 у вікні, 0 вигадок), H — від спільної дати"
else
  bad "старт вікна для окремої моделі не діє: G='$g' H='$h'"
fi
dflt="$(bash "$SCRIPT" "$T/permodel.md" 2>&1 | grep -F '| Model G |')"
if [[ "$dflt" == *"| Model G | 3 | 3 | 2 |"* ]]; then
  ok "без запису для моделі — спільна дата (G: 3 у вікні)"
else
  bad "спільна дата для моделі без власного старту не діє: '$dflt'"
fi

# Дефолт без змінної: Hydrogen і Neon — з 2026-12-02 (рішення yurii, hart-inbox #31; тінь
# Neon до цієї дати в іспит не входить). Neon стоїть ДРУГИМ у переліку — так тест ловить і
# неправильний роздільник, і межу: виклик саме 2026-12-02 — уже у вікні (рецензія #342).
{
  head -4 "$T/stats.md"
  echo "| 2026-11-25 | n1 тінь | Gemini 4 Neon (Medium) | ok | так | 1/0 | **1** — тінь |"
  echo "| 2026-12-02 | n2 | Gemini 4 Neon (Medium) | ok | так | 1/0 | **0** — чисто |"
  echo "| 2026-12-01 | y1 | Gemini 4 Hydrogen (High) | ok | так | 1/0 | **1** — до старту |"
  echo "| 2026-12-02 | y2 | Gemini 4 Hydrogen (High) | ok | так | 1/0 | **0** — чисто |"
} >"$T/defaultwin.md"
dw="$(bash "$SCRIPT" "$T/defaultwin.md" 2>&1)"
nn="$(grep -F '| Gemini 4 Neon (Medium) |' <<<"$dw")"
hy="$(grep -F '| Gemini 4 Hydrogen (High) |' <<<"$dw")"
if [[ "$nn" == *"| Gemini 4 Neon (Medium) | 2 | 1 | 0 | 0% | 0 |"* && "$hy" == *"| Gemini 4 Hydrogen (High) | 2 | 1 | 0 | 0% | 0 |"* ]]; then
  ok "дефолт: Neon і Hydrogen — з 2026-12-02 (тінь і ранні виклики — лише в «усього»)"
else
  bad "дефолтні дати старту не діють: Neon='$nn' Hydrogen='$hy'"
fi

# Межа саме 10, а не «скільки-небудь»: 9 викликів, усі з вигадками, — ще
# рано. Без цього випадку поріг 5 замість 10 проходив набір (мутація M5).
{
  head -4 "$T/stats.md"
  for i in $(seq 10 18); do echo "| 2026-10-$i | e$i | Model E | ok | так | 1/0 | **1** — x |"; done
} >"$T/nine.md"
e="$(bash "$SCRIPT" "$T/nine.md" 2>&1 | grep -F '| Model E |')"
if [[ "$e" == *"| 9 | 9 | 100% |"* && "$e" == *"рано"* ]]; then
  ok "9 викликів навіть зі 100% вигадок → ще «рано судити»: межа саме 10"
else
  bad "Model E (9 викликів, 100%) — вердикт неправильний: '$e'"
fi

# Маркер «не зараховано» діє лише в колонці вигадок — там, де його ставить
# журнал. Ті самі слова в описі задачі виклик із вікна НЕ викидають. Знайдено
# незалежним рев'ю (Gemini 3.1 Pro через agy) 2026-09-23: перша редакція
# шукала маркер у всьому рядку.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-01 | Аналіз багу "платіж не зараховано" | Model F | ok | так | 1/0 | **1** — одна |'
} >"$T/marker.md"
f="$(bash "$SCRIPT" "$T/marker.md" 2>&1 | grep -F '| Model F |')"
if [[ "$f" == *"| 1 | 1 | 1 | 100% | 1 |"* ]]; then
  ok "«не зараховано» в описі задачі не викидає виклик із вікна"
else
  bad "виклик зі словами «не зараховано» в описі задачі випав із вікна: '$f'"
fi

# ─── Сумнів рахується проти моделі (рішення yurii 2026-09-23) ─────────────
# Виклик без підтвердженої моделі пишеться «невідомо → <модель за
# замовчуванням у момент виклику>». З вигадками — зараховується тій моделі:
# сумнів іде проти неї, а не на її користь. Чистий — не зараховується нікому:
# інакше невідомий виклик покращував би чужу статистику.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-01 | g1 | Model G | ok | так | 1/0 | **0** — чисто |'
  echo '| 2026-10-02 | g2 невідомо з вигадками | невідомо → Model G | ok | так | 1/0 | **2** — дві |'
  echo '| 2026-10-03 | g3 невідомо чистий | невідомо → Model G | ok | так | 1/0 | **0** — чисто |'
  echo '| 2026-10-04 | g4 невідомо чистий без моделі | невідомо | ok | так | 1/0 | **0** — чисто |'
} >"$T/unknown.md"
u="$(bash "$SCRIPT" "$T/unknown.md" 2>&1)"
urc=$?
g="$(grep -F '| Model G |' <<<"$u")"
if [[ "$g" == *"| 2 | 2 | 1 | 50% | 2 |"* ]]; then
  ok "невідомий виклик із вигадками пішов у рахунок моделі за замовчуванням, чистий — ні"
else
  bad "Model G: очікувано 2 усього, 2 у вікні, 1 з вигадками, 50%, 2 вигадки — '$g'"
fi
if ((urc == 0)) && ! grep -qE '^\| невідомо' <<<"$u"; then
  ok "чисті невідомі виклики не з'являються окремою «моделлю» і не зараховуються нікому"
else
  bad "чистий невідомий виклик потрапив у таблицю або скрипт упав (rc=$urc): $(grep -E '^\| невідомо' <<<"$u")"
fi

# Невідомий виклик із вигадками, але без моделі за замовчуванням, — дірка в
# даних: сумнів нікому зарахувати. Скрипт мусить відмовити, а не мовчки
# викинути вигадки зі статистики.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-05 | h1 | невідомо | ok | так | 1/0 | **1** — одна |'
} >"$T/orphan.md"
if orphan="$(bash "$SCRIPT" "$T/orphan.md" 2>&1)"; then
  bad "невідомий виклик із вигадками без моделі за замовчуванням пройшов мовчки: $orphan"
else
  if [[ "$orphan" == *"за замовчуванням"* ]]; then
    ok "невідомий виклик із вигадками без моделі за замовчуванням → відмова з поясненням"
  else
    bad "відмова без пояснення, що саме виправити: $orphan"
  fi
fi

# Запис «невідомо» стійкий до написання: велика літера і стрілка без пробілів
# — та сама непідтверджена модель, а не нова «модель» у таблиці. Знайдено
# рев'ю Gemini 3.1 Pro через agy 2026-09-23.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-01 | k1 велика літера | Невідомо → Model K | ok | так | 1/0 | **1** — одна |'
  echo '| 2026-10-02 | k2 без пробілів | невідомо→Model K | ok | так | 1/0 | **1** — одна |'
} >"$T/spelling.md"
sp="$(bash "$SCRIPT" "$T/spelling.md" 2>&1)"
if [[ "$(grep -F '| Model K |' <<<"$sp")" == *"| 2 | 2 | 2 | 100% | 2 |"* ]] && ! grep -qiF 'невідомо' <<<"$sp"; then
  ok "«Невідомо» з великої і «невідомо→X» без пробілів — обидва в рахунку Model K"
else
  bad "написання «невідомо» зламало атрибуцію: $sp"
fi

# Порожньо після стрілки — моделі за замовчуванням не названо: відмова, а не
# «модель без назви».
{
  head -4 "$T/stats.md"
  echo '| 2026-10-03 | k3 | невідомо → | ok | так | 1/0 | **1** — одна |'
} >"$T/empty.md"
if bash "$SCRIPT" "$T/empty.md" >/dev/null 2>&1; then
  bad "«невідомо →» з порожньою моделлю і вигадками пройшов мовчки"
else
  ok "«невідомо →» з порожньою моделлю і вигадками → відмова"
fi

# Позначка «не зараховано» — для викликів БЕЗ тверджень (timeout, зонд). Вигадки
# в такому рядку — суперечність у даних; мовчки викинути їх із вікна означало б
# дати вигадкам зникнути. Скрипт мусить відмовити. Знайдено тим самим рев'ю.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-04 | m1 | Model M | ok | так | 1/0 | **2** — **У вікно OQ-35 не зараховано** |'
} >"$T/contra.md"
if contra="$(bash "$SCRIPT" "$T/contra.md" 2>&1)"; then
  bad "вигадки в рядку «не зараховано» мовчки випали з вікна: $contra"
elif [[ "$contra" == *"не зараховано"* ]]; then
  ok "вигадки в рядку «не зараховано» → відмова з поясненням"
else
  bad "відмова без пояснення суперечності: $contra"
fi

# ─── Маркер — лише повна фраза «У вікно OQ-35 не зараховано» ───────────────
# 2026-09-24 справжній журнал: у колонці вигадок стояло «…не зараховано
# вигадкою», і виклик Opus тихо випав із вікна. Той самий клас, що й «маркер в
# усьому рядку» (рецензія Gemini 2026-09-23): маркер шукали ширше, ніж ставлять.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-01 | q1 | Model Q | ok | так | 1/0 | **0** — одне твердження не зараховано вигадкою |'
  echo '| 2026-10-02 | q2 | Model Q | timeout | n-a | n/a | **0** — тверджень немає. **У вікно OQ-35 не зараховано** |'
} >"$T/phrase.md"
q="$(bash "$SCRIPT" "$T/phrase.md" 2>&1 | grep -F '| Model Q |')"
if [[ "$q" == *"| 2 | 1 | 0 |"* ]]; then
  ok "«не зараховано» у вільному тексті — виклик у вікні; повна фраза-маркер — ні"
else
  bad "маркер розпізнано неправильно: '$q'"
fi

# ─── Справжні знахідки — окрема колонка (рішення yurii 2026-09-24) ─────────
# Вигадки кажуть, скільки моделі не можна вірити; знахідки — скільки вона
# дала. Колонка йде ОСТАННЬОЮ, щоб не зсунути наявні. Рядки до її появи
# значення не мають — там «—», а не вигаданий нуль.
{
  echo '| Дата | Задача | Модель agy | Результат | Вердикт | Кейси | Вигадки | Справжніх знахідок |'
  echo '| - | - | - | - | - | - | - | - |'
  echo '| 2026-09-01 | до вікна | Model R | ok | так | 1/0 | **0** — x | 5 |'
  echo '| 2026-10-01 | r1 | Model R | ok | так | 1/0 | **0** — x | 1 — одна вада |'
  echo '| 2026-10-02 | r2 | Model R | ok | так | 1/0 | **1** — x | **2** — дві |'
  echo '| 2026-10-03 | r3 | Model R | ok | так | 1/0 | **0** — x | — |'
  echo '| 2026-10-04 | s1 | Model S | ok | так | 1/0 | **0** — x | — |'
} >"$T/real.md"
real="$(bash "$SCRIPT" "$T/real.md" 2>&1)"
r="$(grep -F '| Model R |' <<<"$real")"
s="$(grep -F '| Model S |' <<<"$real")"
if [[ "$r" == *"| 3 | 1 | 33% | 1 | 3 |"* ]]; then
  ok "справжні знахідки: 1 + 2 у вікні = 3; до вікна і «—» не рахуються"
else
  bad "справжні знахідки пораховано неправильно: '$r'"
fi
if [[ "$s" == *"| 1 | 0 | 0% | 0 | — |"* ]]; then
  ok "модель лише з «—» у колонці знахідок → «—», а не 0"
else
  bad "лише «—» у колонці знахідок мав дати «—»: '$s'"
fi

# ─── Контрприклади другої рецензії (Gemini 3.8 Flash High, 2026-09-24) ──────
H8='| Дата | Задача | Модель agy | Результат | Вердикт | Кейси | Вигадки | Справжніх знахідок |
| - | - | - | - | - | - | - | - |'

# КП3. Іспит — ПЕРШІ 10 викликів моделі, і вердикт після них остаточний
# (docs/20 OQ-35: «наступні 10 викликів»; правило не переглядається заднім
# числом). Перша редакція рахувала всі виклики, тож модель, що не склала
# іспиту, «відмивалась» чистими викликами Розвідника до «Рев'юер тримається».
{
  echo "$H8"
  for i in $(seq 10 19); do echo "| 2026-10-$i | y | Model Y | ok | так | 1/0 | **$((i < 15 ? 1 : 0))** — x | — |"; done
  for i in $(seq 20 24); do echo "| 2026-10-$i | y | Model Y | ok | так | 1/0 | **0** — x | — |"; done
} >"$T/exam.md"
y="$(bash "$SCRIPT" "$T/exam.md" 2>&1 | grep -F '| Model Y |')"
if [[ "$y" == *"| 15 | 10 | 5 | 50% |"* && "$y" == *"іде з ролі Рев'юера"* && "$y" == *"поза іспитом: 5"* ]]; then
  ok "іспит — перші 10 викликів: 5 чистих після нього вердикт «іде з ролі Рев'юера» не скасовують"
else
  bad "виклики після іспиту змінили вердикт: '$y'"
fi

# КП1. Сумнів — проти моделі, не на її користь: невідомий виклик із
# вигадками йде в її вікно й вигадки, але його знахідки їй НЕ зараховуються.
{
  echo "$H8"
  echo '| 2026-10-01 | g1 | Model G | ok | так | 1/0 | **0** — x | **1** — одна |'
  echo '| 2026-10-02 | g2 | невідомо → Model G | ok | так | 1/0 | **2** — дві | **5** — п’ять |'
} >"$T/borrow.md"
g2="$(bash "$SCRIPT" "$T/borrow.md" 2>&1 | grep -F '| Model G |')"
if [[ "$g2" == *"| 2 | 2 | 1 | 50% | 2 | 1 |"* ]]; then
  ok "невідомий виклик: вигадки — проти моделі, знахідки — не на її користь"
else
  bad "невідомий виклик покращив знахідки моделі: '$g2'"
fi

# КП2. Число вигадок без жирного — однаково число; а рядок у вікні зовсім без
# числа й без маркера — відмова, а не тихий пропуск з іспиту.
{
  echo "$H8"
  echo '| 2026-10-01 | p1 | Model P | ok | так | n/a | 1 — одна вигадка | — |'
} >"$T/plain.md2"
p="$(bash "$SCRIPT" "$T/plain.md2" 2>&1 | grep -F '| Model P |')"
if [[ "$p" == *"| 1 | 1 | 1 | 100% | 1 |"* ]]; then
  ok "«1 — …» без жирного — однаково число вигадок, виклик в іспиті"
else
  bad "число вигадок без ** пропущено: '$p'"
fi
{
  echo "$H8"
  echo '| 2026-10-01 | p2 | Model P | ok | так | n/a | вигадок не рахували | — |'
} >"$T/nonum.md"
if nonum="$(bash "$SCRIPT" "$T/nonum.md" 2>&1)"; then
  bad "рядок у вікні без числа вигадок пройшов мовчки: $nonum"
else
  ok "рядок у вікні без числа вигадок і без маркера → відмова"
fi

# ─── Кількість клітинок у рядку = кількості колонок шапки ──────────────────
# Неекранований `|` у тексті клітинки зсуває ВСІ колонки праворуч: модель,
# вигадки і знахідки читаються з чужих місць, мовчки. Знайдено рецензією
# Claude Opus 4.6 через agy 2026-09-24. Такий рядок — відмова, а не число.
{
  head -4 "$T/stats.md"
  echo '| 2026-10-01 | x1 зламаний | текст | Model X | ok | так | 1/0 | **0** — x |'
} >"$T/shift.md"
if shift_out="$(bash "$SCRIPT" "$T/shift.md" 2>&1)"; then
  bad "рядок із зайвою клітинкою прийнято мовчки: $shift_out"
elif [[ "$shift_out" == *"клітинок"* ]]; then
  ok "рядок із зайвим «|» → відмова з поясненням про кількість клітинок"
else
  bad "відмова без пояснення: $shift_out"
fi
if head -1 <<<"$real" | grep -qF '| Знахідок | Вердикт |'; then
  ok "шапка: «Знахідок» стоїть перед «Вердикт»"
else
  bad "шапка без колонки «Знахідок»: $(head -1 <<<"$real")"
fi

# Контроль сили: той самий журнал без `\|` у клітинці дає ті самі числа.
# Якщо ні — перевірка вище пройшла випадково.
sed 's/ \\| / /' "$T/stats.md" >"$T/plain.md"
plain="$(bash "$SCRIPT" "$T/plain.md" 2>&1 | grep -F '| Model A |')"
if [[ -n "$a" && "$plain" == "$a" ]]; then
  ok "контроль: з \`\\|\` і без нього рядок Model A однаковий"
else
  bad "контроль: \`\\|\` змінює результат — '$a' проти '$plain'"
fi

# ─── Архів і тека agy-stats/ — файл на PR (рішення yurii 2026-10-11, #228) ─
# Фікстури — кожна у своєму каталозі: тека читається поруч з архівом.
H8ROW() { echo "| $1 | $2 | $3 | ok | так | 1/0 | $4 | $5 |"; }

# Порядок файлів теки — з історії git (коміт першого батька, що додав файл), тож
# фікстури з ≥2 файлами — тимчасові git-репо. repo <тека> — порожнє репо з гілкою main.
repo() { git init -q -b main "$1" && mkdir -p "$1/agy-stats"; }
commit() { git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false add -A &&
  git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm "$2"; }

# Числа з архіву й двох файлів теки = числа з одного злитого файла, де рядки стоять у
# порядку потрапляння в main: архів, feat-b.md (доданий раніше), feat-a.md. Без теки
# Model V мала б 2 виклики, а не 3.
R="$T/split"
repo "$R"
{ echo "$H8"; H8ROW 2026-10-01 a1 'Model V' '**1** — x' 1; H8ROW 2026-10-03 a2 'Model V' '**0** — x' '—'; } >"$R/agy-stats.md"
commit "$R" archive
{ echo "$H8"; H8ROW 2026-10-04 c1 'Model W' '**2** — x' 1; } >"$R/agy-stats/feat-b.md"
commit "$R" feat-b
{ echo "$H8"; H8ROW 2026-10-02 b1 'Model V' '**1** — x' '**2** — дві'; H8ROW 2026-10-02 b2 'Model W' '**0** — x' '—'; } >"$R/agy-stats/feat-a.md"
commit "$R" feat-a
mkdir -p "$T/merged"
{
  echo "$H8"
  H8ROW 2026-10-01 a1 'Model V' '**1** — x' 1
  H8ROW 2026-10-03 a2 'Model V' '**0** — x' '—'
  H8ROW 2026-10-04 c1 'Model W' '**2** — x' 1
  H8ROW 2026-10-02 b1 'Model V' '**1** — x' '**2** — дві'
  H8ROW 2026-10-02 b2 'Model W' '**0** — x' '—'
} >"$T/merged/agy-stats.md"
split_out="$(bash "$SCRIPT" "$R/agy-stats.md" 2>&1)"
merged_out="$(bash "$SCRIPT" "$T/merged/agy-stats.md" 2>&1)"
v="$(grep -F '| Model V |' <<<"$split_out")"
w="$(grep -F '| Model W |' <<<"$split_out")"
if [[ "$v" == *"| 3 | 3 | 2 | 67% | 2 | 3 |"* && "$w" == *"| 2 | 2 | 1 | 50% | 2 | 1 |"* ]]; then
  ok "архів + два файли теки: V — 3 виклики, 2 з вигадками, 3 знахідки; W — 2, 1, 1"
else
  bad "архів + тека пораховано неправильно: V '$v', W '$w' ($split_out)"
fi
if [[ -n "$v" && "$split_out" == "$merged_out" ]]; then
  ok "два файли теки + архів = один злитий файл (таблиця слово в слово)"
else
  bad "розбиття на файли змінило числа: розбито:\n$split_out\nзлито:\n$merged_out"
fi

# Контрприклад п.4 (#230): в архіві 10 викликів Model M, рядки 6–10 з вигадкою — 50%,
# «іде з ролі». Новий PR додає файл теки з чистим викликом M, датованим 2026-10-02. Ключ
# за датою ставив його в десятку (40%, «тримається»); тепер він після всього, що є в базі.
R="$T/exam4"
repo "$R"
{ echo "$H8"; for i in $(seq 10); do H8ROW "2026-10-$(printf %02d "$i")" "m$i" 'Model M' "**$((i > 5 ? 1 : 0))** — x" '—'; done; } >"$R/agy-stats.md"
commit "$R" archive
git -C "$R" switch -q -c pr
{ echo "$H8"; H8ROW 2026-10-02 late 'Model M' '**0** — x' '—'; } >"$R/agy-stats/feat-x.md"
commit "$R" pr
m4="$(cd "$R" && JOURNAL_BASE=main bash "$SCRIPT" "$R/agy-stats.md" 2>&1 | grep -F '| Model M |')"
if [[ "$m4" == *"| 11 | 10 | 5 | 50% |"* && "$m4" == *"іде з ролі"* && "$m4" == *"поза іспитом: 1"* ]]; then
  ok "п.4: новий файл з ранньою датою не змінює вердикт, винесений на архіві"
else
  bad "п.4: новий файл переписав вердикт архіву: '$m4'"
fi

# Порядок файлів — порядок потрапляння в main, а не ім'я і не дата: b.md доданий раніше
# за a.md, тож в іспит іде b.md (з вигадкою), a.md — поза іспитом. Файл гілки, якого
# в базі ще немає (0.md), — після всіх, хоч ім'я й дата в нього найраніші.
R="$T/arrival"
repo "$R"
{ echo "$H8"; for i in $(seq 9); do H8ROW "2026-10-0$i" "z$i" 'Model Z' '**0** — x' '—'; done; } >"$R/agy-stats.md"
commit "$R" archive
{ echo "$H8"; H8ROW 2026-10-20 zb 'Model Z' '**1** — x' '—'; } >"$R/agy-stats/b.md"
commit "$R" b
{ echo "$H8"; H8ROW 2026-10-05 za 'Model Z' '**0** — x' '—'; } >"$R/agy-stats/a.md"
commit "$R" a
z="$(cd "$R" && bash "$SCRIPT" "$R/agy-stats.md" 2>&1 | grep -F '| Model Z |')"
if [[ "$z" == *"| 11 | 10 | 1 | 10% | 1 |"* && "$z" == *"поза іспитом: 1"* ]]; then
  ok "порядок файлів — за комітом, що додав файл: b.md раніше за a.md, хоч ім'я й дата пізніші"
else
  bad "порядок файлів не за потраплянням у main: '$z'"
fi
git -C "$R" switch -q -c pr
{ echo "$H8"; H8ROW 2026-10-01 z0 'Model Z' '**0** — x' '—'; } >"$R/agy-stats/0.md"
commit "$R" pr
z0="$(cd "$R" && JOURNAL_BASE=main bash "$SCRIPT" "$R/agy-stats.md" 2>&1 | grep -F '| Model Z |')"
if [[ "$z0" == *"| 12 | 10 | 1 | 10% | 1 |"* && "$z0" == *"поза іспитом: 2"* ]]; then
  ok "файл гілки, якого в базі немає, — після всіх файлів бази"
else
  bad "файл гілки став не в кінці: '$z0'"
fi

# Ім'я, колись додане й видалене в історії бази (рецензія Flash, #230): новий файл PR з
# тим самим іменем — у кінці, а не на місці старого додавання. І навпаки: файл бази,
# видалений і доданий знову, — за останнім додаванням.
R="$T/readd"
repo "$R"
{ echo "$H8"; for i in $(seq 9); do H8ROW "2026-10-0$i" "q$i" 'Model Q' '**0** — x' '—'; done; } >"$R/agy-stats.md"
commit "$R" archive
{ echo "$H8"; H8ROW 2026-10-10 old 'Model Q' '**0** — x' '—'; } >"$R/agy-stats/feat-x.md"
commit "$R" add-x
git -C "$R" rm -q agy-stats/feat-x.md
commit "$R" rm-x
mkdir -p "$R/agy-stats" # git rm прибрав порожню теку
{ echo "$H8"; H8ROW 2026-10-11 qb 'Model Q' '**1** — x' '—'; } >"$R/agy-stats/feat-y.md"
commit "$R" add-y
git -C "$R" switch -q -c pr
{ echo "$H8"; H8ROW 2026-10-12 qx 'Model Q' '**0** — x' '—'; } >"$R/agy-stats/feat-x.md"
commit "$R" pr
q="$(cd "$R" && JOURNAL_BASE=main bash "$SCRIPT" "$R/agy-stats.md" 2>&1 | grep -F '| Model Q |')"
if [[ "$q" == *"| 11 | 10 | 1 | 10% | 1 |"* && "$q" == *"поза іспитом: 1"* ]]; then
  ok "новий файл з іменем колись видаленого файла бази — у кінці, а не на місці старого"
else
  bad "новий файл зайняв місце старого додавання: '$q'"
fi
git -C "$R" switch -q main
{ echo "$H8"; H8ROW 2026-10-12 qx 'Model Q' '**0** — x' '—'; } >"$R/agy-stats/feat-x.md"
commit "$R" readd-x
q2="$(cd "$R" && bash "$SCRIPT" "$R/agy-stats.md" 2>&1 | grep -F '| Model Q |')"
if [[ "$q2" == *"| 11 | 10 | 1 | 10% | 1 |"* && "$q2" == *"поза іспитом: 1"* ]]; then
  ok "файл бази, видалений і доданий знову, — за останнім додаванням"
else
  bad "повторно доданий файл став за першим додаванням: '$q2'"
fi

# Мілкий клон: коміту, що додав файл, в історії немає — відмова з причиною, а не тихо
# інший порядок. Тека поза git при ≥2 файлах — так само.
git clone -q --depth 1 "file://$T/arrival" "$T/shallow" 2>/dev/null
git -C "$T/shallow" switch -q main 2>/dev/null
sh_out="$(cd "$T/shallow" && bash "$SCRIPT" "$T/shallow/agy-stats.md" 2>&1)"
sh_rc=$?
if [[ $sh_rc == 2 && "$sh_out" == *"мілкий клон"* && "$sh_out" != *"| Model Z |"* ]]; then
  ok "мілкий клон з ≥2 файлами теки — відмова (exit 2) з причиною, без таблиці"
else
  bad "мілкий клон: очікував exit 2 і «мілкий клон», отримав $sh_rc: $sh_out"
fi
mkdir -p "$T/nogit/agy-stats"
cp "$T/arrival/agy-stats.md" "$T/nogit/"
cp "$T/arrival/agy-stats/a.md" "$T/arrival/agy-stats/b.md" "$T/nogit/agy-stats/"
ng_out="$(bash "$SCRIPT" "$T/nogit/agy-stats.md" 2>&1)"
ng_rc=$?
if [[ $ng_rc == 2 && "$ng_out" == *"не в git"* ]]; then
  ok "тека поза git з ≥2 файлами — відмова (exit 2)"
else
  bad "тека поза git: очікував exit 2, отримав $ng_rc: $ng_out"
fi

# Контрприклад 3д: ім'я файла теки — лише [A-Za-z0-9._-]+.md (перевід рядка, пробіл,
# кирилиця розірвали б перелік). Відмова, а не тихий пропуск.
mkdir -p "$T/name/agy-stats"
cp "$T/arrival/agy-stats.md" "$T/name/"
cp "$T/arrival/agy-stats/a.md" "$T/name/agy-stats/feat"$'\n'"x.md"
nm_out="$(bash "$SCRIPT" "$T/name/agy-stats.md" 2>&1)"
nm_rc=$?
if [[ $nm_rc == 2 && "$nm_out" == *"ім'я файла теки"* ]]; then
  ok "ім'я файла теки з переводом рядка — відмова (exit 2)"
else
  bad "ім'я з переводом рядка: очікував exit 2, отримав $nm_rc: $nm_out"
fi

# Шапка файла теки — та сама, що в архіві: колонки читаються за місцем, тож переставлені
# колонки мовчки дали б чужі числа. Відмова, а не число.
mkdir -p "$T/head/agy-stats"
{ echo "$H8"; H8ROW 2026-10-01 a1 'Model V' '**0** — x' '—'; } >"$T/head/agy-stats.md"
{
  echo '| Дата | Модель agy | Задача | Результат | Вердикт | Кейси | Вигадки | Справжніх знахідок |'
  echo '| - | - | - | - | - | - | - | - |'
  echo '| 2026-10-02 | Model V | b1 | ok | так | 1/0 | **1** — x | — |'
} >"$T/head/agy-stats/feat-a.md"
if head_out="$(bash "$SCRIPT" "$T/head/agy-stats.md" 2>&1)"; then
  bad "файл теки з іншою шапкою прийнято: $head_out"
elif [[ "$head_out" == *"шапка"*"feat-a.md"* || "$head_out" == *"feat-a.md"*"шапка"* ]] && ! grep -qF '| b1 |' <<<"$head_out"; then
  ok "файл теки з іншою шапкою — відмова з іменем файла"
else
  bad "відмова без пояснення чи файла: $head_out"
fi

# Рядок у файлі теки до шапки — клітинки не звірити: відмова.
mkdir -p "$T/nohead/agy-stats"
cp "$T/head/agy-stats.md" "$T/nohead/agy-stats.md"
H8ROW 2026-10-02 b1 'Model V' '**1** — x' '—' >"$T/nohead/agy-stats/feat-a.md"
if nohead_out="$(bash "$SCRIPT" "$T/nohead/agy-stats.md" 2>&1)"; then
  bad "рядок теки без шапки прийнято: $nohead_out"
elif [[ "$nohead_out" == *"до шапки"* ]]; then
  ok "рядок у файлі теки до шапки — відмова"
else
  bad "відмова без пояснення: $nohead_out"
fi

# Неекранований «|» у файлі теки — відмова з іменем файла (так само, як в архіві).
mkdir -p "$T/shift2/agy-stats"
cp "$T/head/agy-stats.md" "$T/shift2/agy-stats.md"
{ echo "$H8"; echo '| 2026-10-02 | b1 зламаний | текст | Model V | ok | так | 1/0 | **0** — x | — |'; } >"$T/shift2/agy-stats/feat-a.md"
if shift2_out="$(bash "$SCRIPT" "$T/shift2/agy-stats.md" 2>&1)"; then
  bad "зсунутий рядок у теці прийнято: $shift2_out"
elif [[ "$shift2_out" == *"feat-a.md"*"клітинок"* ]]; then
  ok "зсунутий рядок у файлі теки — відмова з іменем файла"
else
  bad "відмова без імені файла: $shift2_out"
fi

# Читаються лише *.md верхнього рівня теки (review-class.sh робить інші файли там
# ризиковими — рядок у них мовчки випав би з іспиту).
mkdir -p "$T/only/agy-stats/sub"
cp "$T/head/agy-stats.md" "$T/only/agy-stats.md"
{ echo "$H8"; H8ROW 2026-10-02 b1 'Model V' '**1** — x' '—'; } >"$T/only/agy-stats/feat-a.md"
cp "$T/only/agy-stats/feat-a.md" "$T/only/agy-stats/notes.txt"
cp "$T/only/agy-stats/feat-a.md" "$T/only/agy-stats/sub/feat-b.md"
only="$(bash "$SCRIPT" "$T/only/agy-stats.md" 2>&1 | grep -F '| Model V |')"
if [[ "$only" == *"| 2 | 2 | 1 | 50% |"* ]]; then
  ok "читаються лише *.md верхнього рівня теки"
else
  bad "прочитано зайве чи не те: '$only'"
fi

# Без спільної бібліотеки — відмова, а не підрахунок самого архіву.
X="$(mktemp -d)"
cp "$SCRIPT" "$X/agy-stats-summary.sh"
lib_out="$(bash "$X/agy-stats-summary.sh" "$T/split/agy-stats.md" 2>&1)"
lib_rc=$?
rm -rf "$X"
if [[ $lib_rc == 2 && "$lib_out" == *"journal-rules.sh"* ]]; then
  ok "без journal-rules.sh — відмова, exit 2"
else
  bad "без journal-rules.sh — очікував exit 2, отримав $lib_rc: $lib_out"
fi

# ─── Мутації: правила архіву й теки тримаються тестом ──────────────────────
if [[ -z "${AGY_STATS_SUMMARY_UNDER_TEST:-}" && $fail == 0 ]]; then
  M="$(mktemp -d)"
  src="$(<"$SCRIPT")"
  lib="$HERE/journal-rules.sh"
  libsrc="$(<"$lib")"
  n=0
  mutate() { # mutate <назва> <було> <стало> [lib] — «було» мусить стояти рівно раз
    local name="$1" from="$2" to="$3" which="${4:-script}" body rest d="$M/$((++n))"
    body="$src"
    [[ "$which" == lib ]] && body="$libsrc"
    rest="${body#*"$from"}"
    if [[ "$rest" == "$body" || "$rest" == *"$from"* ]]; then
      bad "мутант «$name»: текст не знайдено рівно один раз — мутація застаріла"
      return
    fi
    mkdir -p "$d"
    cp "$SCRIPT" "$d/agy-stats-summary.sh"
    cp "$lib" "$d/journal-rules.sh"
    if [[ "$which" == lib ]]; then
      printf '%s\n' "${body/"$from"/"$to"}" >"$d/journal-rules.sh"
    else
      printf '%s\n' "${body/"$from"/"$to"}" >"$d/agy-stats-summary.sh"
    fi
    if AGY_STATS_SUMMARY_UNDER_TEST="$d/agy-stats-summary.sh" bash "$HERE/$(basename "$0")" >"$d/out" 2>&1; then
      bad "мутант ВИЖИВ: $name"
    else
      ok "мутанта вбито: $name"
    fi
  }
  # shellcheck disable=SC2016 # дослівний текст скрипта
  {
    mutate "тека не читається" '[[ -d "$dir" ]] || return 0' 'return 0' lib
    mutate "порядок файлів — за іменем, а не за потраплянням у main" 'sorted="$(journal_order "$dir" "${names[@]}")" || return 2' 'sorted="$(printf '"'"'%s\n'"'"' "${names[@]}" | LC_ALL=C sort)"' lib
    mutate "файли гілки — не в кінці" "printf '1\\t0\\t%s\\n' \"\$n\"" "printf '0\\t0\\t%s\\n' \"\$n\"" lib
    mutate "спершу історія додавань, потім — чи є файл у базі (старий порядок умов)" '    if ! git -C "$repo" cat-file -e "$fork:$rel/$n" 2>/dev/null; then' '    if [[ -z "${arrived[$n]:-}" ]] && ! git -C "$repo" cat-file -e "$fork:$rel/$n" 2>/dev/null; then' lib
    mutate "повторне додавання — за першим" '    arrived[$n]="$c"' '    [[ -n "${arrived[$n]:-}" ]] || arrived[$n]="$c"' lib
    mutate "мілкий клон — не відмова" '[[ "$(git -C "$repo" rev-parse --is-shallow-repository 2>/dev/null)" == false ]] || {' 'true || {' lib
    mutate "ім'я файла теки не звіряється" '    [[ "$f" =~ $JOURNAL_NAME_RE ]] || {' '    true || {' lib
    mutate "шапка теки не звіряється" 'else if (cellsof() != canon) {' 'else if (0) {' lib
    mutate "рядок теки до шапки приймається" 'if (fi > 1 && !cells) {' 'if (0) {' lib
    mutate "зсунутий рядок рахується" 'END { if (bad) exit 3 }' 'END { }' lib
    mutate "\\| не екранується" '{ gsub(/\\\|/, "\037") }' '{ }' lib
    mutate "читаються будь-які файли теки" "-maxdepth 1 -type f -name '*.md'" "-type f" lib
    mutate "дефолту дат старту немає" '${AGY_MODEL_WINDOW_STARTS:-Gemini 4 Hydrogen (High)=2026-12-02;Gemini 4 Neon (Medium)=2026-12-02}' '${AGY_MODEL_WINDOW_STARTS:-}'
    mutate "роздільник дат старту — кома" 'nm = split(mws, pairs, ";")' 'nm = split(mws, pairs, ",")'
    mutate "день старту — ще не у вікні" 'if (date < ((model in mstart) ? mstart[model] : ws)) next' 'if (date <= ((model in mstart) ? mstart[model] : ws)) next'
    mutate "лише архів, без journal_rows" 'journal_rows "$FILE" | awk' "sed 's/\\\\|/\\x1f/g' \"\$FILE\" | awk"
  }
  rm -rf "$M"
fi

if ((fail)); then
  echo "Провалено."
  exit 1
fi
echo "Усі тести пройдено."
