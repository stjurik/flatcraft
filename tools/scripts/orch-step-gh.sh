#!/usr/bin/python3 -I
"""orch-step-gh.sh — двері КРОКУ оркестратора до hart-inbox (S3b′, Б11; ADR-044 п.4, п.6).

Мова — Python, назва `.sh` — з контракту S3.

ЧОМУ ОКРЕМО ВІД orch-gh.sh. Ці двері кличе лише `orchestrator-step.sh` поза моделлю: до
сесії (`state` — чи можна крокувати) і після неї (`heartbeat` — запис про крок). Їх немає ні в
allow профілю, ні в `excludedCommands`. Модель може постити коментарі від App (`orch-gh.sh comment`), тож
серцебиття App ПІДПИСАНЕ: рядок `sig:` — HMAC-SHA256 полів ключем, похідним від приватного
ключа App, якого модель не читає (пісочниця; доводить S3b′-3). Серцебиття App без чинного
підпису не рахується; `comment` до того ж відмовляє на тексті із заголовком серцебиття.

  orch-step-gh.sh state
      → один рядок JSON:
        {"stop": bool, "sprint": <n>|null,
         "heartbeat": {"at": ISO, "ok_at": ISO|null, "host": "A8"|"T470"}|null}
  orch-step-gh.sh heartbeat <файл>
      файл — рівно чотири рядки «ключ: значення» (host, at, result, ok_at); двері самі
      складають текст коментаря і оновлюють своє попереднє серцебиття в записі спринту
      (чи створюють перше).

ПРАВИЛА (S3, «Двері кроку»):
- спринт — ЄДИНИЙ відкритий запис з міткою `спринт`; два чи нуль → `sprint: null`
  (`heartbeat` тоді відмовляє: писати нікуди);
- `stop` — мітка `STOP` на будь-якому відкритому записі hart-inbox або файл ~/STOP;
- серцебиття — коментар у записі спринту, перший рядок якого рівно HEADER, з рядками
  `host: A8|T470`, `at`, `ok_at`; автор — App (тоді обов'язковий чинний `sig:`) або
  `stjurik` (T470, без підпису: моделі на A8 його логін недоступний); `at` не з майбутнього
  (> зараз + 5 хв); береться найновіше за `at`; читаються коментарі за останні 48 год.

Транспорт, токен (на кожен виклик, лише hart-inbox), пагінація й перевірка відповідей —
з orch-gh.sh у libexec (завантажується як модуль; файлів клону ці двері не читають).

Коди: 0 — готово; 126 — відмова до запиту; 1 — GitHub відповів не так; 3 — немає ключа
App (S3c `--dry-run` друкує «пропущено»; токен не карбується).
"""

import datetime
import hashlib
import hmac
import importlib.machinery
import importlib.util
import json
import os
import pwd
import re
import stat
import sys

SEAMS = os.path.realpath(__file__).startswith("/tmp/")


def seam(name: str, default: str) -> str:
    return (os.environ.get(name) or default) if SEAMS else default


LIBEXEC = seam("ORCH_LIBEXEC", "/usr/local/libexec/a8-orch")
HOME = pwd.getpwuid(os.geteuid()).pw_dir
APP_DIR = seam("ORCH_APP_DIR", os.path.join(HOME, ".config/hart-app"))
STOP_FILE = seam("ORCH_STOP_FILE", os.path.join(HOME, "STOP"))

REPO = "hart-inbox"
HEADER = "## Серцебиття оркестратора"
# Логін App у коментарях. Справжню назву App ще не створено (hart-inbox #30, розділ A):
# коли буде — звірити й, за потреби, виправити тут (НЕ ПЕРЕВІРЕНО).
APP_LOGIN = "hart-orchestrator[bot]"
HUMAN_LOGIN = "stjurik"
HOSTS = ("A8", "T470")
RESULT = re.compile(r"[a-z][a-z_]{0,19}\Z")
MAX_FILE = 4096
# Серцебиття «з майбутнього» не приймаємо: годинники розходяться на хвилини, не більше.
FUTURE_SLACK = datetime.timedelta(minutes=5)
# Скільки історії коментарів спринту читати: крок — кожні 30 хв, своє серцебиття App
# оновлює PATCH (updated_at свіже); 48 год з запасом покривають і T470.
WINDOW = datetime.timedelta(hours=48)

# Транспорт — з orch-gh.sh поряд (root, libexec): той самий токен, curl, пагінація.
try:
    _loader = importlib.machinery.SourceFileLoader("orch_gh", os.path.join(LIBEXEC, "orch-gh.sh"))
    _spec = importlib.util.spec_from_loader("orch_gh", _loader)
    assert _spec is not None
    gh = importlib.util.module_from_spec(_spec)
    sys.dont_write_bytecode = True  # жодного __pycache__ у libexec (рецензія безпеки #374)
    _loader.exec_module(gh)
except (OSError, SyntaxError):
    print(f"orch-step-gh: ПОМИЛКА — orch-gh.sh у {LIBEXEC} не завантажено", file=sys.stderr)
    sys.exit(1)


class NoAppKey(Exception):
    """Ключа App немає — код 3, токен не карбується."""


def labels(issue: dict) -> set[str]:
    """Назви міток запису без урахування регістру: на GitHub `stop` і `STOP` — одна мітка,
    тож порівняння з урахуванням регістру мовчки пропустило б STOP (fail-open)."""
    return {
        str(lb.get("name")).casefold() for lb in gh.lst(issue.get("labels")) if isinstance(lb, dict)
    }


def now() -> datetime.datetime:
    raw = seam("ORCH_NOW", "")  # лише в копії з /tmp/ — для детермінованих тестів
    if raw:
        return datetime.datetime.strptime(raw, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def iso(t: datetime.datetime) -> str:
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def sig_key() -> bytes:
    """Ключ підпису серцебиття — похідний від приватного ключа App (модель його не читає)."""
    # Тека, FIFO, порожній файл чи будь-яка помилка читання — «ключа немає» (код 3): з
    # порожнього «ключа» вийшов би всім відомий підпис, FIFO без O_NONBLOCK завис би.
    data = b""
    try:
        fd = os.open(
            os.path.join(APP_DIR, "private-key.pem"), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
        )
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise NoAppKey()
            while chunk := os.read(fd, 65536):
                data += chunk
        finally:
            os.close(fd)
    except OSError:
        raise NoAppKey() from None
    if not data:
        raise NoAppKey()
    return hashlib.sha256(b"hart-heartbeat-v1\n" + data).digest()


def sign(key: bytes, sprint: int, f: dict[str, str]) -> str:
    """Підпис полів, прив'язаний до запису спринту: копія тіла в інший спринт не чинна.
    JSON — однозначний розбір, хоч би як змінилась валідація окремих полів."""
    msg = json.dumps(
        [sprint, f["host"], f["at"], f["result"], f["ok_at"]], ensure_ascii=False
    ).encode()
    return hmac.new(key, msg, hashlib.sha256).hexdigest()


def iso_ok(s: str | None) -> bool:
    """ISO-час UTC, що справді існує: `2026-99-99T99:99:99Z` проходить регулярку, але не сюди."""
    if s is None or not gh.ISO.match(s):
        return False
    try:
        datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return False
    return True


def open_issues() -> list[dict]:
    items = gh.paginate(f"{gh.repo_path(REPO)}/issues?state=open&per_page=100", REPO)
    return [i for i in items if isinstance(i, dict) and "pull_request" not in i]


def sprint_of(issues: list[dict]) -> int | None:
    found = [i.get("number") for i in issues if "спринт" in labels(i)]
    if len(found) == 1 and type(found[0]) is int:  # bool — не номер
        return found[0]
    return None


def parse_heartbeat(body: str) -> dict | None:
    """Поля серцебиття з тексту коментаря; None — якщо це не серцебиття.

    Перший рядок — рівно HEADER (не «починається з»); `host`, `at` і `ok_at` обов'язкові,
    `at` — справжня дата; `ok_at` — справжня дата чи «—» (→ null)."""
    lines = body.split("\n")
    if lines[0].rstrip("\r") != HEADER:
        return None
    fields: dict[str, str] = {}
    for line in lines[1:]:
        m = re.fullmatch(r"(host|at|ok_at|result|sig): (\S+)", line.strip())
        if m and m.group(1) not in fields:
            fields[m.group(1)] = m.group(2)
    host, at, ok_at = fields.get("host"), fields.get("at"), fields.get("ok_at")
    if host not in HOSTS or not iso_ok(at):
        return None
    if ok_at != "—" and not iso_ok(ok_at):  # немає ok_at (None) — теж не серцебиття
        return None
    if "result" in fields and not RESULT.match(fields["result"]):
        return None
    return {
        "at": at,
        "ok_at": None if ok_at == "—" else ok_at,
        "host": host,
        "_raw": fields,  # для звірки підпису; у вивід state не йде
    }


def heartbeats(n: int, key: bytes) -> list[tuple[dict, dict]]:
    """[(коментар, поля)] справжніх серцебить у записі n, у порядку створення.

    App — лише з чинним підписом; людина (`stjurik`) — без підпису; `at` не з майбутнього."""
    t = now()
    since = iso(t - WINDOW)
    comments = gh.paginate(
        f"{gh.repo_path(REPO)}/issues/{n}/comments?per_page=100&since={since}", REPO
    )
    limit = iso(t + FUTURE_SLACK)
    out = []
    for c in comments:
        if not isinstance(c, dict):
            continue
        author = gh.login(c.get("user"))
        if author not in (APP_LOGIN, HUMAN_LOGIN):
            continue
        hb = parse_heartbeat(str(c.get("body") or ""))
        if hb is None or hb["at"] > limit:
            continue
        raw = hb.pop("_raw")
        if author == APP_LOGIN:
            got = raw.get("sig", "")
            # Байти, не рядки: compare_digest на не-ASCII рядку кидає TypeError.
            if "result" not in raw or not hmac.compare_digest(
                got.encode(), sign(key, n, raw).encode()
            ):
                continue
        out.append((c, hb))
    return out


def v_state(args: list[str]) -> object:
    if args:
        gh.refuse("state без аргументів")
    # Локальний STOP — кроку не буде; мережа й токен не потрібні. Будь-яка помилка, крім
    # «файла немає» (напр. EACCES), — теж stop: STOP читається не м'якше, ніж пишеться.
    try:
        os.lstat(STOP_FILE)
        local_stop = True
    except FileNotFoundError:
        local_stop = False
    except OSError:
        local_stop = True
    if local_stop:
        return {"stop": True, "sprint": None, "heartbeat": None}
    key = sig_key()  # немає ключа App → NoAppKey (код 3) до будь-якого запиту
    issues = open_issues()
    stop = any("stop" in labels(i) for i in issues)
    sprint = sprint_of(issues)
    hb = None
    if sprint is not None:
        found = heartbeats(sprint, key)
        if found:
            hb = max((h for _, h in found), key=lambda h: h["at"])
    return {"stop": stop, "sprint": sprint, "heartbeat": hb}


def read_heartbeat_file(path: str) -> dict[str, str]:
    """Файл кроку: звичайний, мій, не симлінк, ≤ 4 КіБ, рівно 4 рядки host/at/result/ok_at."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        gh.refuse("файл серцебиття не відкрито (немає чи симлінк)")
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or st.st_size > MAX_FILE:
            gh.refuse("файл серцебиття: не звичайний, не мій чи завеликий")
        raw = os.read(fd, MAX_FILE + 1)
    finally:
        os.close(fd)
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        gh.refuse("файл серцебиття не в UTF-8")
    # Лише `\n` як роздільник: `\r`, `\x0c` та інші керівні — відмова, а не «ще один рядок».
    if any(c != "\n" and not c.isprintable() for c in text):
        gh.refuse("файл серцебиття: керівні символи")
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    fields: dict[str, str] = {}
    for line in lines:
        m = re.fullmatch(r"(host|at|result|ok_at): (\S+)", line)
        if not m or m.group(1) in fields:
            gh.refuse("файл серцебиття: рядок не з переліку чи повтор")
        fields[m.group(1)] = m.group(2)
    if set(fields) != {"host", "at", "result", "ok_at"}:
        gh.refuse("файл серцебиття: потрібні рівно host, at, result, ok_at")
    if fields["host"] not in HOSTS or not iso_ok(fields["at"]):
        gh.refuse("файл серцебиття: host чи at поза форматом")
    if not RESULT.match(fields["result"]):
        gh.refuse("файл серцебиття: result поза форматом")
    if fields["ok_at"] != "—" and not iso_ok(fields["ok_at"]):
        gh.refuse("файл серцебиття: ok_at — ISO-час чи «—»")
    return fields


def v_heartbeat(args: list[str]) -> object:
    if len(args) != 1:
        gh.refuse("heartbeat <файл>")
    f = read_heartbeat_file(args[0])
    key = sig_key()  # немає ключа App → NoAppKey (код 3) до будь-якого запиту
    sprint = sprint_of(open_issues())
    if sprint is None:
        raise gh.ApiError("немає єдиного запису «спринт» — серцебиття писати нікуди")
    body = (
        f"{HEADER}\n\n"
        f"host: {f['host']}\nat: {f['at']}\nresult: {f['result']}\nok_at: {f['ok_at']}\n"
        f"sig: {sign(key, sprint, f)}\n"
    )
    # Своє попереднє серцебиття (від App) оновлюємо, а не плодимо коментар щопівгодини.
    mine = [c for c, _ in heartbeats(sprint, key) if gh.login(c.get("user")) == APP_LOGIN]
    cid = mine[-1].get("id") if mine else None
    if type(cid) is int:  # bool чи рядок — не id: створюємо новий, а не PATCH навмання
        gh.expect("PATCH", f"{gh.repo_path(REPO)}/issues/comments/{cid}", REPO, (200,), {"body": body})
        return {"sprint": sprint, "comment": cid, "updated": True}
    doc = gh.expect("POST", f"{gh.repo_path(REPO)}/issues/{sprint}/comments", REPO, (201,), {"body": body})
    return {"sprint": sprint, "comment": gh.obj(doc).get("id"), "updated": False}


VERBS = {"state": v_state, "heartbeat": v_heartbeat}


def main(argv: list[str]) -> int:
    try:
        if len(argv) < 2 or argv[1] not in VERBS:
            gh.refuse("дієслово — лише state, heartbeat")
        out = VERBS[argv[1]](argv[2:])
    except gh.Refused as e:
        print(f"orch-step-gh: ВІДХИЛЕНО — {e}", file=sys.stderr)
        return 126
    except NoAppKey:
        print("orch-step-gh: немає ключа App — токен не карбую", file=sys.stderr)
        return 3
    except gh.ApiError as e:
        print(f"orch-step-gh: ПОМИЛКА — {e}", file=sys.stderr)
        return 1
    json.dump(out, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
