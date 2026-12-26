#!/usr/bin/python3 -I
"""orch-gh.sh — двері оркестратора до GitHub з фіксованими дієсловами (S3b′, ADR-044 п.4, п.6).

Мова — Python, назва `.sh` — з контракту S3 (allow профілю A8 називає саме цей шлях).

ЧОМУ. Модель кроку працює в пісочниці й токена App не має (S3b) — це властивість пісочниці
й профілю, а не цих дверей: двері й ключ App належать тому самому uid (ADR-044 п.6), і що
пісочниця справді не пускає до ключа, середовища дверей і /proc, ще доводять проби на A8
до підключення дверей у профіль (S3b′-3). Пише в GitHub і читає
приватний hart-inbox вона лише цими дверима: вони йдуть поза пісочницею
(excludedCommands), лежать у libexec (root, модель файл не змінить), токен карбують самі
на кожен виклик (gh-app-token.sh, S3d) і нікуди його не передають. Модель бачить дієслова,
а не `gh api`: довільного шляху API тут немає.

  orch-gh.sh comment <repo> <n> <файл з outbox>
  orch-gh.sh ready <n> | draft <n> | update-branch <n>          # PR у flatcraft
  orch-gh.sh label <repo> <n> <+мітка|-мітка>…
  orch-gh.sh inbox-list
  orch-gh.sh inbox-new <файл з outbox> <мітка>…                 # новий запис hart-inbox
  orch-gh.sh inbox-close <n>
  orch-gh.sh process-issue <файл з outbox>                     # задача «правило трьох» у flatcraft
  orch-gh.sh issue <repo> <n> [--since <ISO-час>]
  orch-gh.sh pr-list
  orch-gh.sh pr <n>

`repo` — лише flatcraft або hart-inbox; `n` — число; `--since` — YYYY-MM-DDTHH:MM:SSZ.
  orch-gh.sh review-status <n> <sha> [--after-update <sha-рецензованої>]

`inbox-new` — запис для yurii (orchestrator-autonomy.md §7.1): перший рядок файла —
`# Заголовок`, далі тіло; мітки — з того самого білого списку, щонайменше одна. Відкритий
запис з таким самим заголовком уже є — код 4, другого не буде: крок іде щопівгодини у свіжій
сесії й інакше плодив би однакові записи. `inbox-close` не закриває запис з міткою `спринт`,
`STOP` чи `клас-A` (код 4): їх веде людина.

`process-issue` — єдине, що двері створюють у публічному flatcraft: перший рядок файла мусить
починатися з «# Змінити процес (правило трьох): » (CLAUDE.md §0 п.6). Кличе його fail-classes.sh
через orch-fail-publish.sh, у плані моделі такого дієслова немає. Відкрита задача App з такою самою
назвою вже є — повертає її номер, другої не створює.

`review-status` ставить статус `review` = success на голові PR `n` (ADR-044 п.6, Hydrogen
п.7). Це СИГНАЛ оркестратора, не шлюз безпеки: без `--after-update` двері не знають, чи
рецензія справді була (модель кличе їх сама); шлюз — Approve code owner. Чужий review ≠
success на голові двері не перекривають; PR має бути відкритим з базою main. Без `--after-update` — після рецензії саме цієї голови. З `--after-update R` — лише для
злиття `main` у PR без ручних змін: останній статус `review` на R — success від App; `sha` —
merge-коміт з батьками (R, M); M — предок `main`; `git merge-tree --write-tree R M` чисте і
його дерево = дерево `sha`. Об'єкти git — свіжим `fetch` у тимчасовий голий репозиторій (не
в клон і не з його конфігом), посилання звіряються з API. Код гілки не виконується.

МЕЖІ.
- Відмова — код 126 ДО будь-якого запиту (і до карбування токена); повідомлення не
  повторює аргументів моделі. Помилка GitHub — код 1, лише HTTP-код і `message`.
- `<файл>` читає orch-outbox-read.py з libexec (лише ~/outbox, O_NOFOLLOW, власник,
  st_nlink == 1, ≤ 64 КіБ — S3b′-1).
- Коментар у flatcraft (публічний) — лише після check-leak.sh з libexec: адреса в тексті,
  збій перевірки чи відсутній файл відомої адреси — відмова (ADR-044 п.5, умова 6).
- Мітки: `ai-*`, `STOP`, `спринт` — відмова, вшита тут; решта — точний збіг з
  orch-labels.tsv з libexec. У шляху DELETE мітка лише закодована (`/`, `..`, `%` до
  ресурсу не доходять).
- Токен — у заголовку, який curl читає з memfd (`--header @/dev/fd/N`), тіло — зі stdin:
  ні токена, ні тексту моделі в argv (`ps`). `curl -q`: ~/.curlrc не читається.
- Пагінація: усі сторінки за `Link: rel="next"`, але з посилання береться лише запит, шлях — свій
  (посилання на інший хост чи ресурс — помилка, токен туди не піде); понад 1000 елементів,
  понад 11 сторінок чи повтор адреси — помилка, а не обрізання й не вічний цикл.
- ready/draft — у REST їх немає, лише GraphQL: два ФІКСОВАНІ запити, модель дає тільки n.
- Усі дочірні процеси — з чистим середовищем (PATH, LANG, HOME з passwd).

Шви для тестів (ORCH_LIBEXEC, ORCH_CURL) діють, лише коли скрипт лежить у /tmp/
(fail closed, як orch-queue.sh). `-I`: python не бере PYTHON* і не додає теку скрипта
й cwd у sys.path.
"""

import json
import os
import shutil
import signal
import stat
import tempfile
import pwd
import re
import subprocess
import sys
import unicodedata
import urllib.parse

OWNER = "stjurik"
API = "https://api.github.com"
REPOS = ("flatcraft", "hart-inbox")
MAX_ITEMS = 1000
# Сторінок — не більше, ніж треба на MAX_ITEMS по 100, плюс одна: порожні сторінки з
# rel="next" не крутять цикл вічно.
MAX_PAGES = MAX_ITEMS // 100 + 1
MAX_TITLE = 200
NUM = re.compile(r"[1-9][0-9]{0,6}\Z")
ISO = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\Z")
SHA = re.compile(r"[0-9a-f]{40}\Z")
# Логін App у статусах і коментарях. App ще не створено (hart-inbox #30, розділ A) — звірити
# після створення (НЕ ПЕРЕВІРЕНО). orch-step-gh.sh бере той самий.
APP_LOGIN = "hart-orchestrator[bot]"
REVIEW_CONTEXT = "review"
GIT_URL = "https://github.com/stjurik/flatcraft.git"
MARK = b"\n@@ORCH@@"

SEAMS = os.path.realpath(__file__).startswith("/tmp/")


def seam(name: str, default: str) -> str:
    return (os.environ.get(name) or default) if SEAMS else default


LIBEXEC = seam("ORCH_LIBEXEC", "/usr/local/libexec/a8-orch")
CURL = seam("ORCH_CURL", "/usr/bin/curl")
# Файл відомої адреси для check-leak; на A8 його кладе роль. Шлях вшито: значення `none`
# (перевірка без цього файла) двері передати не можуть.
LEAK_FILE = seam("ORCH_LEAK_FILE", "/etc/a8/orch-leak/origin-host")
LEAK_TIMEOUT = 60
GIT_BIN = seam("ORCH_GIT_BIN", "/usr/bin/git")
GIT_TIMEOUT = int(seam("ORCH_GIT_TIMEOUT", "300"))
HOME = pwd.getpwuid(os.geteuid()).pw_dir
CLEAN_ENV = {"PATH": "/usr/bin:/bin", "LANG": "C.UTF-8", "HOME": HOME}
if SEAMS:
    for k in ("STUB_LOG", "STUB_FIX", "ORCH_OUTBOX", "ORCH_OWNER_UID"):
        if k in os.environ:
            CLEAN_ENV[k] = os.environ[k]

GQL_READY = (
    "mutation($id:ID!){markPullRequestReadyForReview(input:{pullRequestId:$id})"
    "{pullRequest{number isDraft}}}"
)
GQL_DRAFT = (
    "mutation($id:ID!){convertPullRequestToDraft(input:{pullRequestId:$id})"
    "{pullRequest{number isDraft}}}"
)


class Refused(Exception):
    """Відмова до запиту — код 126."""


class ApiError(Exception):
    """GitHub відповів не так — код 1."""


class Unmet(Exception):
    """Запити пройшли, але умови дієслова не виконано (не голова, ручні зміни…) — код 4."""


def printable(s: object, n: int = 200) -> str:
    """Чужий текст у stderr — лише друковані символи (\\r, ESC не керують журналом)."""
    return "".join(c if c.isprintable() else " " for c in str(s)[:n])


def relay_stderr(raw: bytes) -> None:
    """stderr дочірнього процесу — моделі лише друкованими символами, по рядку, не більше 20."""
    for line in raw.decode("utf-8", "replace").splitlines()[:20]:
        print(f"  {printable(line, 300)}", file=sys.stderr)


def http_error(code: int, doc: object) -> ApiError:
    msg = doc.get("message", "") if isinstance(doc, dict) else ""
    return ApiError(f"HTTP {code}" + (f": {printable(msg)}" if msg else ""))


def obj(x: object) -> dict:
    """Поле відповіді, яке мусить бути об'єктом; інакше — порожній (далі — ApiError, не traceback)."""
    return x if isinstance(x, dict) else {}


def dirty_env() -> list[str]:
    """Змінні, через які інтерпретатор чи git виконали б чужий код (ADR-044 п.5, умова 2).

    Сигналізатор, не бар'єр (рецензія #377, п. I). Конструктор бібліотеки з LD_PRELOAD
    виконується ще на старті інтерпретатора, до цієї перевірки, під тим самим uid. Тож проти
    нього відмова запізно: вона лише показує, що середовище брудне, і не дає дверям далі
    читати ключ і йти в мережу. `PYTHON*` шебанг `-I` і так ігнорує, а git дверей іде з
    власним середовищем. Бар'єр — не пустити змінну в процес: хук (умова 1) не пускає
    `ЗМІННА=…` перед дверима, а `export` у сесії має виключити проба S3f."""
    return sorted(
        k for k, v in os.environ.items()
        if v and (k.startswith(("LD_", "PYTHON", "GIT_")) or k in ("BASH_ENV", "ENV"))
    )  # fmt: skip


def refuse(why: str) -> None:
    raise Refused(why)


# --- токен і транспорт -------------------------------------------------------------

_tokens: dict[str, str] = {}


def token(repo: str) -> str:
    """Токен на один репозиторій; карбується на виклик дверей, не зберігається."""
    if repo not in _tokens:
        try:
            r = subprocess.run(
                [os.path.join(LIBEXEC, "gh-app-token.sh"), repo],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=CLEAN_ENV,
                check=False,
            )
        except OSError:
            raise ApiError("gh-app-token.sh не запустився") from None
        t = r.stdout.decode("ascii", "replace").strip()
        relay_stderr(r.stderr)
        # Межа та сама, що в gh-app-token.sh: формат `ghs_APPID_JWT` — ~520 знаків, «.» і «-».
        if r.returncode != 0 or not re.fullmatch(r"[A-Za-z0-9_.-]{20,4096}", t):
            raise ApiError(f"токен App не викарбувано (код {r.returncode})")
        _tokens[repo] = t
    return _tokens[repo]


def call(method: str, url: str, repo: str, body: object = None) -> tuple[int, object, str]:
    """Один запит. Повертає (HTTP-код, JSON або None, заголовок Link)."""
    if not url.startswith(API + "/"):
        raise ApiError("адреса поза api.github.com")
    hfd = os.memfd_create("orch-gh-hdr")
    try:
        os.write(hfd, f"Authorization: Bearer {token(repo)}\n".encode())
        os.lseek(hfd, 0, os.SEEK_SET)
        cmd = [
            CURL, "-q", "-sS", "-g", "--proto", "=https", "--max-time", "60", "-X", method,
            "-H", "Accept: application/vnd.github+json",
            "-H", "X-GitHub-Api-Version: 2022-11-28",
            "--header", f"@/dev/fd/{hfd}",
            "-w", "\n@@ORCH@@%{http_code} %header{link}",
        ]  # fmt: skip
        data = b""
        if body is not None:
            cmd += ["-H", "Content-Type: application/json", "--data-binary", "@-"]
            data = json.dumps(body, ensure_ascii=False).encode()
        cmd.append(url)
        try:
            r = subprocess.run(
                cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=CLEAN_ENV,
                pass_fds=(hfd,), check=False,
            )  # fmt: skip
        except OSError:
            raise ApiError("curl не запустився") from None
    finally:
        os.close(hfd)
    relay_stderr(r.stderr)
    if r.returncode != 0:
        raise ApiError(f"curl не зміг (код {r.returncode})")
    raw, sep, tail = r.stdout.rpartition(MARK)
    if not sep:
        raise ApiError("відповідь без коду")
    code_s, _, link = tail.decode("ascii", "replace").partition(" ")
    try:
        doc = json.loads(raw) if raw.strip() else None
    except ValueError:
        doc = None
    return int(code_s) if code_s.isdigit() else 0, doc, link.strip()


def expect(method: str, path: str, repo: str, ok: tuple[int, ...], body: object = None) -> object:
    code, doc, _ = call(method, API + path, repo, body)
    if code not in ok:
        raise http_error(code, doc)
    return doc


def next_link(link: str) -> str | None:
    for part in link.split(","):
        m = re.fullmatch(r'\s*<([^>]*)>\s*;\s*rel="next"\s*', part)
        if m:
            return m.group(1)
        # «next» у формі, якої шаблон не знає, — відмова, а не мовчазна перша сторінка.
        if re.search(r"rel\s*=\s*\"?[^,]*\bnext\b", part, re.IGNORECASE):
            raise ApiError("заголовок Link з next у незнайомій формі")
    return None


def next_page(url: str, path: str, repo: str) -> str | None:
    """Адреса наступної сторінки: НАШ шлях і лише запит із посилання GitHub; None — відмова.

    GitHub називає сторінку або тим самим шляхом, або через номер репозиторію:
    `https://api.github.com/repositories/<id>/issues/72/comments?…&page=2`. Другу форму двері
    колись відкидали, і крок на A8 падав, щойно коментарів спринту за вікно ставало понад 100
    (26.12.2026). Номер ми не звіряємо й шлях із посилання не беремо: запит іде на той самий
    ресурс, що й перша сторінка, тож `..`, `%2e` чи чужий номер вивести токен не можуть.
    Хвіст після репозиторію мусить збігатися дослівно; усе інше — відмова. Запит
    (`?after=…%3D`) лишаємо як є: курсор GitHub у ньому закодований.
    """
    base = path.partition("?")[0]
    tail = base.removeprefix(f"/repos/{OWNER}/{repo}/")
    link_path, _, query = url.removeprefix(API).partition("?")
    if link_path != base and not re.fullmatch(rf"/repositories/[0-9]+/{re.escape(tail)}", link_path):
        return None
    if not re.fullmatch(r"[A-Za-z0-9%&=._~:+-]+", query):
        return None
    return f"{API}{base}?{query}"


def paginate(path: str, repo: str, key: str | None = None) -> list:
    """Усі сторінки; наступна — лише в межах того самого репозиторію на api.github.com."""
    items: list = []
    url: str | None = API + path
    seen: set[str] = set()
    while url:
        if url in seen or len(seen) >= MAX_PAGES:
            raise ApiError("пагінація зациклилась чи понад межу сторінок")
        seen.add(url)
        code, doc, link = call("GET", url, repo)
        if code != 200:
            raise http_error(code, doc)
        page = doc.get(key) if (key and isinstance(doc, dict)) else doc
        if not isinstance(page, list):
            raise ApiError("сторінка — не список")
        items += page
        if len(items) > MAX_ITEMS:
            raise ApiError(f"понад {MAX_ITEMS} елементів — не обрізаю мовчки")
        following = next_link(link)
        url = next_page(following, path, repo) if following is not None else None
        if following is not None and url is None:
            raise ApiError("наступна сторінка — не той самий ресурс на api.github.com")
    return items


def lst(x: object) -> list:
    """Поле-список відповіді; null чи інше — порожній список, не TypeError."""
    return x if isinstance(x, list) else []


def login(u: object) -> str | None:
    return u.get("login") if isinstance(u, dict) else None


# --- перевірки аргументів (усі — до запиту) -----------------------------------------


def arg_repo(s: str) -> str:
    if s not in REPOS:
        refuse("репозиторій — лише flatcraft або hart-inbox")
    return s


def arg_num(s: str) -> str:
    if not NUM.match(s):
        refuse("номер — лише число")
    return s


def read_outbox(name: str) -> str:
    try:
        r = subprocess.run(
            [os.path.join(LIBEXEC, "orch-outbox-read.py"), name],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=CLEAN_ENV,
            check=False,
        )
    except OSError:
        refuse("читач outbox не запустився")
    relay_stderr(r.stderr)
    if r.returncode != 0:
        refuse("файл не пройшов перевірки outbox")
    try:
        text = r.stdout.decode("utf-8")
    except UnicodeDecodeError:
        refuse("файл не в UTF-8")
    if not text.strip():
        refuse("файл порожній")
    return text


def leak_check(text: str) -> None:
    """Текст для публічного репозиторію — через check-leak.sh; не «чисто» — відмова.

    Модель сама його запустити не може, а приватні записи з адресами читає (ADR-044 п.5,
    умова 6). Збій, тайм-аут чи відсутній файл відомої адреси — теж відмова. Текст іде через
    memfd: на диску копії не лишається. Ловить лише адреси, що потрапили в текст випадково: ні переказ
    приватного запису, ні навмисно спотворену адресу не зупинить."""
    fd = os.memfd_create("orch-gh-leak")
    try:
        with os.fdopen(os.dup(fd), "wb") as f:
            f.write(text.encode())
        r = subprocess.run(
            [os.path.join(LIBEXEC, "check-leak.sh"), f"/dev/fd/{fd}"],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env={**CLEAN_ENV, "LEAK_ORIGIN_FILE": LEAK_FILE}, pass_fds=(fd,),
            cwd="/", timeout=LEAK_TIMEOUT, check=False,
        )  # fmt: skip
    except (OSError, subprocess.TimeoutExpired):
        refuse("check-leak не відпрацював — публікувати не можна")
    finally:
        os.close(fd)
    if r.returncode != 0:
        relay_stderr(r.stdout + r.stderr)
        refuse("текст не пройшов check-leak")


def load_labels() -> dict[str, set[str]]:
    allowed: dict[str, set[str]] = {r: set() for r in REPOS}
    try:
        with open(os.path.join(LIBEXEC, "orch-labels.tsv"), encoding="utf-8") as f:
            for line in f:
                line = line.rstrip("\n")
                if not line or line.startswith("#"):
                    continue
                repo, sep, name = line.partition("\t")
                if sep and repo in allowed and name and not re.search(r"\s", name):
                    allowed[repo].add(name)
    except (OSError, UnicodeDecodeError):
        refuse("список міток у libexec не прочитано")
    return allowed


def hard_denied(name: str) -> bool:
    """Мітки, які двері не чіпають ніколи — незалежно від файла списку."""
    low = name.casefold()
    return low.startswith("ai-") or low in ("stop", "спринт")


# --- дієслова -----------------------------------------------------------------------


def repo_path(repo: str) -> str:
    return f"/repos/{OWNER}/{repo}"


def v_comment(args: list[str]) -> object:
    if len(args) != 3:
        refuse("comment <repo> <n> <файл з outbox>")
    repo, n = arg_repo(args[0]), arg_num(args[1])
    text = read_outbox(args[2])
    if looks_like_heartbeat(text):
        refuse("текст виглядає як серцебиття — його пишуть лише двері кроку")
    if repo == "flatcraft":
        leak_check(text)
    doc = expect("POST", f"{repo_path(repo)}/issues/{n}/comments", repo, (201,), {"body": text})
    d = doc if isinstance(doc, dict) else {}
    return {"id": d.get("id"), "html_url": d.get("html_url")}


# Невидимі символи, якими можна «сховати» заголовок від startswith: BOM, нульової ширини.
_INVISIBLE = "\ufeff\u200b\u200c\u200d\u2060"


def looks_like_heartbeat(text: str) -> bool:
    """Чи починається текст із заголовка серцебиття (після пробілів і невидимих символів, без
    урахування регістру). Серцебиття пишуть лише двері кроку (orch-step-gh.sh); коментар від
    App з таким заголовком — підробка (рецензія безпеки #374). Це оборона вглиб: справжність
    серцебиття App тримає підпис у самих дверях кроку."""
    i = 0
    # Усі пробільні (\v, \f, NBSP, \u2028, \u3000 …) і всі керівні/форматні (Cc, Cf — BOM,
    # нульова ширина): GitHub міг би обрізати частину з них, і тоді першим рядком став би HEADER.
    while i < len(text) and (
        text[i].isspace() or text[i] in _INVISIBLE or unicodedata.category(text[i]) in ("Cc", "Cf")
    ):
        i += 1
    head = unicodedata.normalize("NFKC", text[i : i + 64]).casefold()
    return head.startswith("## серцебиття")


def get_pr(n: str) -> dict:
    doc = expect("GET", f"{repo_path('flatcraft')}/pulls/{n}", "flatcraft", (200,))
    if not isinstance(doc, dict):
        raise ApiError("PR — не об'єкт")
    return doc


def v_ready_draft(args: list[str], want_draft: bool) -> object:
    if len(args) != 1:
        refuse("ready|draft <n>")
    n = arg_num(args[0])
    pr = get_pr(n)
    if bool(pr.get("draft")) == want_draft:
        return {"number": int(n), "draft": want_draft, "changed": False}
    q = GQL_DRAFT if want_draft else GQL_READY
    doc = expect("POST", "/graphql", "flatcraft", (200,), {"query": q, "variables": {"id": pr.get("node_id")}})
    if not isinstance(doc, dict) or doc.get("errors"):
        raise ApiError("GraphQL повернув помилку")
    # «changed: true» — лише коли GitHub підтвердив новий стан, а не за самим кодом 200.
    pr_after = obj(next(iter(obj(doc.get("data")).values()), None)).get("pullRequest")
    if obj(pr_after).get("isDraft") is not want_draft:
        raise ApiError("GraphQL не підтвердив новий стан чернетки")
    return {"number": int(n), "draft": want_draft, "changed": True}


def v_update_branch(args: list[str]) -> object:
    if len(args) != 1:
        refuse("update-branch <n>")
    n = arg_num(args[0])
    head = obj(get_pr(n).get("head")).get("sha", "")
    if not SHA.match(str(head)):
        raise ApiError("голова PR — не sha")
    # expected_head_sha: якщо голова змінилась між читанням і PUT, GitHub відмовить.
    expect("PUT", f"{repo_path('flatcraft')}/pulls/{n}/update-branch", "flatcraft", (202,),
           {"expected_head_sha": head})  # fmt: skip
    return {"number": int(n), "update_branch": "queued", "from_head": head}


def v_label(args: list[str]) -> object:
    if len(args) < 3:
        refuse("label <repo> <n> <+мітка|-мітка>…")
    repo, n = arg_repo(args[0]), arg_num(args[1])
    allowed = load_labels()[repo]
    add: list[str] = []
    rm: list[str] = []
    for op in args[2:]:
        sign, name = op[:1], op[1:]
        if sign not in ("+", "-") or not name:
            refuse("мітка — лише +назва або -назва")
        if hard_denied(name):
            refuse("ai-*, STOP і спринт двері не чіпають")
        if name not in allowed:
            refuse("мітки немає в білому списку цього репозиторію")
        (add if sign == "+" else rm).append(name)
    base = f"{repo_path(repo)}/issues/{n}/labels"
    if add:
        expect("POST", base, repo, (200,), {"labels": add})
    for name in rm:
        # 404 — мітки на записі вже немає; результат той самий.
        expect("DELETE", f"{base}/{urllib.parse.quote(name, safe='')}", repo, (200, 404))
    return {"number": int(n), "added": add, "removed": rm}


def open_inbox() -> list[dict]:
    items = paginate(f"{repo_path('hart-inbox')}/issues?state=open&per_page=100", "hart-inbox")
    return [i for i in items if isinstance(i, dict) and "pull_request" not in i]


def v_inbox_list(args: list[str]) -> object:
    if args:
        refuse("inbox-list без аргументів")
    return [
        {
            "number": i.get("number"),
            "title": i.get("title"),
            "labels": [lb.get("name") for lb in lst(i.get("labels")) if isinstance(lb, dict)],
            "updated_at": i.get("updated_at"),
        }
        for i in open_inbox()
    ]


def v_inbox_new(args: list[str]) -> object:
    if len(args) < 2:
        refuse("inbox-new <файл з outbox> <мітка>…")
    allowed = load_labels()["hart-inbox"]
    names = list(dict.fromkeys(args[1:]))
    for name in names:
        if hard_denied(name):
            refuse("ai-*, STOP і спринт двері не чіпають")
        if name not in allowed:
            refuse("мітки немає в білому списку цього репозиторію")
    head, _, body = read_outbox(args[0]).partition("\n")
    title = head[2:].strip() if head.startswith("# ") else ""
    if not title or len(title) > MAX_TITLE or not title.isprintable():
        refuse(f"перший рядок файла — «# Заголовок», до {MAX_TITLE} друкованих символів")
    if not body.strip():
        refuse("у файлі немає тіла запису")
    if looks_like_heartbeat(body):
        refuse("текст виглядає як серцебиття — його пишуть лише двері кроку")
    for i in open_inbox():
        if str(i.get("title")).strip().casefold() == title.casefold():
            raise Unmet(f"відкритий запис з таким заголовком уже є: {i.get('number')}")
    doc = obj(expect("POST", f"{repo_path('hart-inbox')}/issues", "hart-inbox", (201,),
                     {"title": title, "body": body.strip() + "\n", "labels": names}))  # fmt: skip
    if not isinstance(doc.get("number"), int):
        raise ApiError("GitHub не назвав номера нового запису")
    return {"number": doc["number"], "html_url": doc.get("html_url")}


PROCESS_TITLE = "Змінити процес (правило трьох): "


def v_process_issue(args: list[str]) -> object:
    if len(args) != 1:
        refuse("process-issue <файл з outbox>")
    text = read_outbox(args[0])
    head, _, body = text.partition("\n")
    title = head[2:].strip() if head.startswith("# ") else ""
    if not title.startswith(PROCESS_TITLE) or len(title) > MAX_TITLE or not title.isprintable():
        refuse(f"перший рядок файла — «# {PROCESS_TITLE}<клас>», до {MAX_TITLE} друкованих символів")
    if not body.strip():
        refuse("у файлі немає тіла задачі")
    if not all(line.isprintable() for line in body.split("\n")):
        refuse("у тілі задачі є керівні чи невидимі знаки")
    leak_check(text)
    # Крок, убитий після створення, не записав номера: наступний мусить знайти ту саму задачу.
    # Лише власну: назву чужої задачі в публічному репозиторії може вибрати будь-хто.
    path = f"{repo_path('flatcraft')}/issues"
    for i in paginate(f"{path}?state=open&per_page=100", "flatcraft"):
        i = obj(i)
        if "pull_request" not in i and i.get("title") == title and login(i.get("user")) == APP_LOGIN:
            return {"number": i.get("number"), "html_url": i.get("html_url"), "created": False}
    doc = obj(expect("POST", path, "flatcraft", (201,), {"title": title, "body": body.strip() + "\n"}))
    if not isinstance(doc.get("number"), int):
        raise ApiError("GitHub не назвав номера нової задачі")
    return {"number": doc["number"], "html_url": doc.get("html_url"), "created": True}


def v_inbox_close(args: list[str]) -> object:
    if len(args) != 1:
        refuse("inbox-close <n>")
    n = arg_num(args[0])
    path = f"{repo_path('hart-inbox')}/issues/{n}"
    doc = expect("GET", path, "hart-inbox", (200,))
    if not isinstance(doc, dict) or not isinstance(doc.get("labels"), list):
        raise ApiError("запис — не об'єкт з мітками")
    # API issues віддає й PR: без цієї перевірки номер PR закрив би PR.
    if "pull_request" in doc:
        raise Unmet("це PR, а не запис")
    names = {str(obj(lb).get("name") or "").casefold() for lb in doc["labels"]}
    if "" in names:
        raise ApiError("мітка запису без назви")
    if names & {"спринт", "stop", "клас-a"}:
        raise Unmet("запис із міткою спринт, STOP чи клас-A закриває людина")
    if doc.get("state") == "closed":
        return {"number": int(n), "state": "closed", "changed": False}
    # Відкритий запис без міток ще ніхто не розібрав: закритий, він зник би з даних кроку.
    if not names:
        raise Unmet("запис без міток ще не розібрано — спершу мітка")
    done = expect("PATCH", path, "hart-inbox", (200,), {"state": "closed"})
    if obj(done).get("state") != "closed":
        raise ApiError("GitHub не підтвердив закриття")
    return {"number": int(n), "state": "closed", "changed": True}


def v_pr_list(args: list[str]) -> object:
    if args:
        refuse("pr-list без аргументів")
    return [
        {
            "number": p.get("number"),
            "title": p.get("title"),
            "head": obj(p.get("head")).get("sha"),
            "branch": obj(p.get("head")).get("ref"),
            "base": obj(p.get("base")).get("ref"),
            "draft": p.get("draft"),
            "author": login(p.get("user")),
            "labels": [lb.get("name") for lb in lst(p.get("labels")) if isinstance(lb, dict)],
            "updated_at": p.get("updated_at"),
        }
        for p in paginate(f"{repo_path('flatcraft')}/pulls?state=open&per_page=100", "flatcraft")
        if isinstance(p, dict)
    ]


def v_issue(args: list[str]) -> object:
    since = None
    if len(args) == 4 and args[2] == "--since":
        if not ISO.match(args[3]):
            refuse("--since — лише YYYY-MM-DDTHH:MM:SSZ")
        since = args[3]
    elif len(args) != 2:
        refuse("issue <repo> <n> [--since <ISO-час>]")
    repo, n = arg_repo(args[0]), arg_num(args[1])
    doc = expect("GET", f"{repo_path(repo)}/issues/{n}", repo, (200,))
    if not isinstance(doc, dict):
        raise ApiError("запис — не об'єкт")
    d = doc
    q = "per_page=100" + (f"&since={since}" if since else "")
    comments = paginate(f"{repo_path(repo)}/issues/{n}/comments?{q}", repo)
    return {
        "number": d.get("number"),
        "title": d.get("title"),
        "state": d.get("state"),
        "author": login(d.get("user")),
        "labels": [lb.get("name") for lb in lst(d.get("labels")) if isinstance(lb, dict)],
        "body": d.get("body"),
        "comments": [
            {"author": login(c.get("user")), "created_at": c.get("created_at"), "body": c.get("body")}
            for c in comments
            if isinstance(c, dict)
        ],
    }


def v_pr(args: list[str]) -> object:
    if len(args) != 1:
        refuse("pr <n>")
    n = arg_num(args[0])
    pr = get_pr(n)
    head = str(obj(pr.get("head")).get("sha", ""))
    if not SHA.match(head):
        raise ApiError("голова PR — не sha")
    rp = repo_path("flatcraft")
    statuses = paginate(f"{rp}/commits/{head}/statuses?per_page=100", "flatcraft")
    checks = paginate(f"{rp}/commits/{head}/check-runs?per_page=100", "flatcraft", "check_runs")
    reviews = paginate(f"{rp}/pulls/{n}/reviews?per_page=100", "flatcraft")
    return {
        "number": pr.get("number"),
        "head": head,
        "draft": pr.get("draft"),
        "state": pr.get("state"),
        "merged": pr.get("merged"),
        "author": login(pr.get("user")),
        "base": obj(pr.get("base")).get("ref"),
        "statuses": [
            {"context": s.get("context"), "state": s.get("state"), "creator": login(s.get("creator"))}
            for s in statuses
            if isinstance(s, dict)
        ],
        "checks": [
            {"name": c.get("name"), "status": c.get("status"), "conclusion": c.get("conclusion"),
             "app": obj(c.get("app")).get("slug")}  # fmt: skip
            for c in checks
            if isinstance(c, dict)
        ],
        "reviews": [
            {"author": login(r.get("user")), "state": r.get("state"), "commit_id": r.get("commit_id"),
             "submitted_at": r.get("submitted_at")}  # fmt: skip
            for r in reviews
            if isinstance(r, dict)
        ],
    }


def git(gdir: str, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    """git у тимчасовому голому репозиторії: без системного/глобального конфігу, хуків,
    fsmonitor, запиту пароля; протоколи — лише https (у тесті з /tmp — ще file)."""
    proto = ["-c", "protocol.allow=never", "-c", "protocol.https.allow=always"]
    if SEAMS and os.environ.get("ORCH_GIT_URL"):
        proto += ["-c", "protocol.file.allow=always"]
    env = {
        "PATH": "/usr/bin:/bin", "LANG": "C", "HOME": "/nonexistent",
        "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
    }  # fmt: skip
    # fsckObjects: отримані об'єкти перевіряються на цілісність; gc.auto=0 — без фонового gc.
    cmd = [GIT_BIN, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
           "-c", "credential.helper=", "-c", "fetch.fsckObjects=true", "-c", "gc.auto=0",
           *proto, "--git-dir", gdir, *args]  # fmt: skip
    # Окрема група процесів: за тайм-аутом убиваємо всю групу (git-remote-https та інших
    # нащадків), а не лише git — інакше вони лишаються сиротами.
    try:
        p = subprocess.Popen(
            cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env=env, start_new_session=True,
        )  # fmt: skip
    except OSError:
        raise ApiError("git не запустився") from None
    try:
        out, err = p.communicate(timeout=GIT_TIMEOUT)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        p.communicate()
        raise ApiError(f"git {args[0]} не вклався в {GIT_TIMEOUT} с") from None
    r = subprocess.CompletedProcess(cmd, p.returncode, out, err)
    if check and r.returncode != 0:
        relay_stderr(r.stderr)
        raise ApiError(f"git {args[0]} не вдався (код {r.returncode})")
    return r


def rev(gdir: str, what: str) -> str:
    out = git(gdir, "rev-parse", "--verify", "--end-of-options", what).stdout.decode().strip()
    if not SHA.match(out):
        raise ApiError("git rev-parse — не sha")
    return out


def last_review_status(sha: str) -> dict | None:
    """Найновіший статус контексту review на коміті (API віддає статуси від нових до старих)."""
    for st in paginate(f"{repo_path('flatcraft')}/commits/{sha}/statuses?per_page=100", "flatcraft"):
        if isinstance(st, dict) and st.get("context") == REVIEW_CONTEXT:
            return st
    return None


def check_merge_update(n: str, sha: str, reviewed: str) -> None:
    """Умови --after-update (S3 S3b′, №2): інакше Unmet і потрібна рецензія дельти."""
    st = last_review_status(reviewed)
    if not st or st.get("state") != "success" or login(st.get("creator")) != APP_LOGIN:
        raise Unmet("останній статус review на рецензованому коміті — не success від App")
    main_doc = expect("GET", f"{repo_path('flatcraft')}/branches/main", "flatcraft", (200,))
    main_sha = str(obj(obj(main_doc).get("commit")).get("sha", ""))
    if not SHA.match(main_sha):
        raise ApiError("голова main — не sha")
    url = (os.environ.get("ORCH_GIT_URL") or GIT_URL) if SEAMS else GIT_URL
    # Тимчасовий репозиторій — у власній теці оркестратора, не в /tmp і не за TMPDIR
    # викликача: туди пісочниця моделі писати не має (НЕ ПЕРЕВІРЕНО — проби S3b′-3); git не
    # перераховує хеш об'єкта при читанні, тож підмінений файл об'єкта обдурив би merge-tree.
    base = seam("ORCH_GIT_TMP", os.path.join(HOME, ".cache", "orch-gh-git"))
    try:
        os.makedirs(base, mode=0o700, exist_ok=True)
        st = os.lstat(base)
        bad_base = (
            stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode)
            or st.st_uid != os.geteuid() or st.st_mode & 0o077
        )  # fmt: skip
        if bad_base:
            raise ApiError("тека тимчасових репозиторіїв — симлінк, чужа чи відкрита групі/іншим")
        tmp = tempfile.mkdtemp(prefix="run.", dir=base)
    except OSError:
        # Файл чи битий симлінк на місці теки — теж відмова з поясненням, не traceback.
        raise ApiError("тека тимчасових репозиторіїв недоступна") from None
    try:
        gdir = os.path.join(tmp, "objects.git")
        git(gdir, "init", "--bare", "-q", gdir)
        git(gdir, "fetch", "-q", "--no-tags", "--no-write-fetch-head", url,
            f"+refs/pull/{n}/head:refs/orch/pr", "+refs/heads/main:refs/orch/main")  # fmt: skip
        # Посилання з мережі — лише разом з API: інакше чужий «main» міг би містити будь-яке M.
        if rev(gdir, "refs/orch/pr") != sha or rev(gdir, "refs/orch/main") != main_sha:
            raise Unmet("отримані посилання не збігаються з API (голова PR чи main)")
        parents = rev_parents(gdir, sha)
        if len(parents) != 2 or parents[0] != reviewed:
            raise Unmet("sha — не merge-коміт з рецензованим комітом першим батьком")
        merged = parents[1]
        if git(gdir, "merge-base", "--is-ancestor", merged, main_sha, check=False).returncode != 0:
            raise Unmet("другий батько злиття — не з main")
        mt = git(gdir, "merge-tree", "--write-tree", reviewed, merged, check=False)
        if mt.returncode != 0:
            raise Unmet("злиття з main має конфлікти (merge-tree)")
        tree = mt.stdout.decode().splitlines()[0].strip() if mt.stdout else ""
        if tree != rev(gdir, f"{sha}^{{tree}}"):
            raise Unmet("у злитті є ручні зміни: дерево ≠ результату merge-tree")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def rev_parents(gdir: str, sha: str) -> list[str]:
    out = git(gdir, "rev-list", "--parents", "-n", "1", sha).stdout.decode().split()
    if not out or out[0] != sha or not all(SHA.match(p) for p in out):
        raise ApiError("git rev-list — не той формат")
    return out[1:]


def v_review_status(args: list[str]) -> object:
    reviewed = None
    if len(args) == 4 and args[2] == "--after-update":
        reviewed = args[3]
    elif len(args) != 2:
        refuse("review-status <n> <sha> [--after-update <sha>]")
    n = arg_num(args[0])
    sha = args[1]
    if not SHA.match(sha) or (reviewed is not None and not SHA.match(reviewed)):
        refuse("sha — лише 40 hex")
    pr = get_pr(n)
    if pr.get("state") != "open" or obj(pr.get("base")).get("ref") != "main":
        raise Unmet("PR не відкритий чи база — не main")
    head = str(obj(pr.get("head")).get("sha", ""))
    if head != sha:
        raise Unmet("sha — не поточна голова PR")
    # Рішення людини чи рецензента на цій голові (failure/error) не перекриваємо своїм success.
    cur = last_review_status(sha)
    if cur is not None and cur.get("state") != "success":
        raise Unmet("на голові вже стоїть review ≠ success — не перекриваю")
    if reviewed is not None:
        check_merge_update(n, sha, reviewed)
    desc = "рецензію розібрано" if reviewed is None else "злиття main без ручних змін"
    expect("POST", f"{repo_path('flatcraft')}/statuses/{sha}", "flatcraft", (201,),
           {"state": "success", "context": REVIEW_CONTEXT, "description": desc})  # fmt: skip
    return {"number": int(n), "sha": sha, "status": "success", "after_update": reviewed}


VERBS = {
    "comment": v_comment,
    "ready": lambda a: v_ready_draft(a, False),
    "draft": lambda a: v_ready_draft(a, True),
    "update-branch": v_update_branch,
    "label": v_label,
    "inbox-list": v_inbox_list,
    "inbox-new": v_inbox_new,
    "inbox-close": v_inbox_close,
    "process-issue": v_process_issue,
    "issue": v_issue,
    "pr-list": v_pr_list,
    "pr": v_pr,
    "review-status": v_review_status,
}


def main(argv: list[str]) -> int:
    try:
        if dirty_env():
            refuse("середовище з LD_*, BASH_ENV, ENV, PYTHON* чи GIT_* — двері не запускаються")
        if len(argv) < 2 or argv[1] not in VERBS:
            refuse("дієслово — лише " + ", ".join(VERBS))
        out = VERBS[argv[1]](argv[2:])
    except Refused as e:
        print(f"orch-gh: ВІДХИЛЕНО — {e}", file=sys.stderr)
        return 126
    except ApiError as e:
        print(f"orch-gh: ПОМИЛКА — {e}", file=sys.stderr)
        return 1
    except Unmet as e:
        print(f"orch-gh: УМОВИ НЕ ВИКОНАНО — {e}", file=sys.stderr)
        return 4
    json.dump(out, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
