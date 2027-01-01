#!/usr/bin/env python3
"""check-callers.py — чи є в репозиторії виклик для кожного скрипта (#285, ADR-045 етап 2).

ЧОМУ ЦЕ ІСНУЄ. Клас «код є, запускає його ніщо»: скрипт має тести, CI зелений, а в
роботі його ніхто не кличе (weekly-digest.ts, fail-classes.sh). Власний тест цього не
бачить — він сам і є єдиним викликом.

ЩО Є ВИКЛИКОМ (план погодив yurii 2026-12-22):
  1. машина: workflow, lefthook, Dockerfile, задачі й шаблони Ansible, служба з
     tools/systemd/, хук у
     .claude/settings*.json, крок встановлення package.json, pre/post-крок команди,
     яку саму хтось кличе;
  2. інший скрипт, якщо його самого хтось кличе (два покинуті скрипти одне одного не
     рятують);
  3. чинна інструкція з переліку DOCS: повний шлях скрипта в коді Markdown або його
     команда `pnpm`.
НЕ Є ВИКЛИКОМ: *.test.*, коментар, дозвіл `Bash(…)` у профілі, verify.yml (звіряє копію,
а не запускає), ADR, журнали, старі промпти.

ВИНЯТКИ — tools/uncalled-scripts.tsv. Зайвий виняток (скрипт уже кличуть або його
немає) — теж помилка: інакше перелік застаріває мовчки. Те, що кличе скрипт-виняток,
покинутим не вважається.

ЧОГО НЕ ДОВОДИТЬ. Ловить забутий скрипт, а не навмисний обхід: приманку в документі чи
рядку коду за виклик вважатиме. Два скрипти з однаковим ім'ям у різних теках не
розрізняє — виклик одного прикриє другий. Крок workflow з `if: false` чи ім'я скрипта в
`name:` теж зійде за виклик. Навпаки, ` #` усередині лапок обрізає решту рядка: справжній
виклик після нього не видно, і перевірка дарма червона. Що виклик записано — не доказ, що він справді відбувся (таймер
вимкнено, інструкцію не виконали). Ім'я скрипта в рядку-повідомленні іншого скрипта
теж зійде за виклик. Функцій без виклику не бачить — лише файли.

Використання: python3 tools/scripts/check-callers.py [--root <репо>] [--list]
  --list — для кожного скрипта надрукувати, хто його кличе.
Вихід: 0 — гаразд; 1 — є покинутий скрипт або хибний виняток; 2 — збій середовища.
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

EXCEPTIONS = "tools/uncalled-scripts.tsv"

# Чинні інструкції. Перелік закритий навмисно: згадка в журналі чи старому промпті не
# означає, що скрипт хтось запускає. Новий runbook додається сюди окремим рядком.
DOCS = [
    "CLAUDE.md",
    "AGENTS.md",
    "apps/api/README.md",
    "apps/web/README.md",
    "docs/08_DEPLOYMENT.md",
    "docs/09_STAGING_PREFLIGHT.md",
    "docs/11_OBSERVABILITY.md",
    "docs/16_AUTONOMOUS_RUNS.md",
    "docs/17_AI_BUGFIX_FLOW.md",
    "docs/18_NEW_PART_SPEC.md",
    "docs/19_A8_PREFLIGHT.md",
    "docs/promts/orchestrator-autonomy.md",
    "docs/promts/orchestrator-step.md",
    "docs/promts/orchestrator-t470-launch.md",
    "infra/ansible/roles/a8/README.md",
    "infra/discord/MANUAL_SETUP.md",
    "infra/discord/README.md",
]

SCRIPT_RE = re.compile(
    r"^(?:.*/)?scripts/.*\.(?:sh|py|ts|js|mjs|cjs)$|^infra/.*\.(?:sh|py)(?:\.j2)?$"
)
MACHINE_RE = re.compile(
    r"^\.github/workflows/.*\.ya?ml$|^lefthook\.yml$|(?:^|/)[^/]*Dockerfile$"
    r"|^infra/(?:ansible|compose)/(?!.*\.md$)(?!.*/verify\.yml$)"
    r"|^tools/systemd/[^/]+\.service$"
)
# Далі не літера й не ще одне розширення: x.sh.bak — не виклик x.sh, «x.sh.» — виклик.
NAME_END = r"(?![\w-]|\.\w)"
LIFECYCLE = {"prepare", "preinstall", "install", "postinstall"}


def without_comments(path, text):
    if re.search(r"\.(?:ts|js|mjs|cjs)$", path):
        text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
        # `//` після «:» чи лапки — це адреса, а не коментар.
        return re.sub(r"(?<![:\"'`\w])//.*", "", text)
    if path.endswith(".j2"):
        text = re.sub(r"\{#.*?#\}", "", text, flags=re.S)
    if path.startswith("tools/systemd/"):
        # У юнітах systemd рядок-коментар починається і з «;».
        text = re.sub(r"(?m)^\s*;.*", "", text)
    if path.startswith(".github/workflows/"):
        # Фільтр тригера називає файл, а не запускає його.
        text = re.sub(r"(?m)^(\s*)paths(?:-ignore)?:(?: *\[.*\]| *\n(?:\1\s*- .*\n?)+)", "", text)
    if re.search(r"\.py(?:\.j2)?$", path):
        text = re.sub(r"\"\"\".*?\"\"\"|\'\'\'.*?\'\'\'", "", text, flags=re.S)
    return re.sub(r"(?m)(^|[\s;])#.*", r"\1", text)


def expand_loops(text):
    """`src: …/{{ item }}.sh` + `loop:` → по рядку на кожен елемент циклу (a8-ctl)."""
    out = [text]
    for task in re.split(r"(?m)^(?=\s*- name:)", text):
        loop = re.search(r"(?m)^\s*loop:\s*\n((?:\s*- .*\n?|\s*\n)+)", task)
        if not loop:
            continue
        items = re.findall(r"(?m)^\s*- [\"']?([\w./-]+)[\"']?\s*$", loop.group(1))
        lines = [ln for ln in task.splitlines() if re.search(r"{{\s*item\s*}}", ln)]
        out += [re.sub(r"{{\s*item\s*}}", i, ln) for i in items for ln in lines]
    return "\n".join(out)


def markdown_code(text):
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    fence = r"(?ms)^\s*```.*?^\s*```"
    fenced = [without_comments("", block) for block in re.findall(fence, text)]
    return "\n".join(fenced + re.findall(r"`[^`\n]+`", re.sub(fence, "", text)))


def npm_target(call, multiple=False):
    """Аргументи після `pnpm` чи `turbo` → (назви команд, пакет із --filter або None)."""
    names, package = [], None
    words = iter(re.sub(r"[\"'()]", " ", call).split())
    for word in words:
        if word == "--":
            break
        if word in ("--filter", "-F"):
            package = next(words, None)
        elif word.startswith("--filter="):
            package = word.removeprefix("--filter=")
        elif not word.startswith("-") and word != "run":
            names.append(word)
            if not multiple:
                break
    return names, package


def is_test(path):
    return ".test." in path.rsplit("/", 1)[-1]


class Repo:
    def __init__(self, root):
        self.root = Path(root)
        listed = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z"],
            check=True, capture_output=True, text=True,
        ).stdout.split("\0")[:-1]
        self.files = [f for f in listed if (self.root / f).is_file()]
        self.scripts = [
            f for f in self.files if SCRIPT_RE.match(f) and not is_test(f)
        ]
        self.packages = {}
        for f in self.files:
            if re.search(r"(?:^|/)package\.json$", f) and "/fixtures/" not in f:
                self.packages[f] = json.loads(self.read(f))

    def read(self, path):
        return (self.root / path).read_text(encoding="utf-8", errors="replace")


def name_pattern(script):
    """Як скрипт називають у коді. У теках scripts/ пакетів — лише з «scripts/»: імена
    на зразок diff.ts надто загальні. TS у збірці стає .js, шаблон кличуть і з .j2."""
    name = script.removesuffix(".j2").rsplit("/", 1)[-1]
    tail = re.escape(name)
    if name.endswith(".ts"):
        tail = re.escape(name[:-3]) + r"\.(?:ts|js)"
    if script.endswith(".j2"):
        tail += r"(?:\.j2)?"
    generic = "/scripts/" in script and not script.startswith("tools/scripts/")
    if generic:
        subdir = script.rsplit("/scripts/", 1)[1].rpartition("/")
        tail = re.escape(subdir[0] + subdir[1]) + tail
    head = r"(?<![\w.-])scripts/" if generic else r"(?<![\w.-])"
    return re.compile(head + tail + NAME_END)


def hook_commands(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "command" and isinstance(value, str):
                yield value
            else:
                yield from hook_commands(value)
    elif isinstance(node, list):
        for value in node:
            yield from hook_commands(value)


def find_callers(repo, seeds=()):
    """{скрипт: хто кличе} — усе, до чого можна дійти від справжніх викликів і seeds."""
    machine = {}
    for f in repo.files:
        if MACHINE_RE.search(f) and f not in repo.scripts and not is_test(f):
            machine[f] = expand_loops(without_comments(f, repo.read(f)))
        elif re.match(r"^\.claude/settings[^/]*\.json$", f):
            hooks = json.loads(repo.read(f)).get("hooks", {})
            machine[f] = "\n".join(hook_commands(hooks))
    docs = {f: markdown_code(repo.read(f)) for f in DOCS if f in repo.files}
    code = {
        s: re.sub(r"Bash\([^)\n]*\)", "", without_comments(s, repo.read(s)))
        for s in repo.scripts
    }

    live = {s: EXCEPTIONS for s in seeds}
    live_npm = {}
    npm = {
        (f, name): cmd
        for f, pkg in repo.packages.items()
        for name, cmd in (pkg.get("scripts") or {}).items()
    }

    def npm_called(key, text, inside):
        f, name = key
        own = repo.packages[f].get("name")
        for call in re.findall(r"\bturbo\b([^\n`|&;]*)", text):
            names, package = npm_target(call, multiple=True)
            if name in names and package in (None, own):
                return True
        for call in re.findall(r"\bpnpm\b([^\n`|&;]*)", text):
            names, package = npm_target(call)
            here = package == own if package else f == inside
            if name in names and here:
                return True
        return False

    def scan(source, text, by_path_only=False, inside="package.json"):
        """inside — чий це `pnpm x` без --filter: команда пакета кличе свій же пакет."""
        found = False
        for s in repo.scripts:
            if s in live or s == source:
                continue
            pattern = (
                re.compile(r"(?<![\w./-])(?:\./)?" + re.escape(s) + NAME_END)
                if by_path_only
                else name_pattern(s)
            )
            if pattern.search(text):
                live[s] = source
                found = True
        for key in npm:
            if key not in live_npm and npm_called(key, text, inside):
                live_npm[key] = source
                found = True
        return found

    for f, text in machine.items():
        scan(f, text)
    for f, text in docs.items():
        scan(f, text, by_path_only=True)
    for f, name in npm:
        if name in LIFECYCLE:
            live_npm.setdefault((f, name), "встановлення пакета")

    scanned = set()
    while True:
        for f, name in npm:
            base = re.sub(r"^(?:pre|post)", "", name)
            if base != name and (f, base) in live_npm:
                live_npm.setdefault((f, name), f"крок команди «{base}»")
        todo = [k for k in [*live, *live_npm] if k not in scanned]
        if not todo:
            return live
        for k in todo:
            scanned.add(k)
            if isinstance(k, tuple):
                scan(f"{k[0]} «{k[1]}»", npm[k], inside=k[0])
            else:
                scan(k, code[k])


def read_exceptions(repo, errors):
    listed = {}
    if not (repo.root / EXCEPTIONS).is_file():
        return listed
    for n, line in enumerate(repo.read(EXCEPTIONS).splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        where = f"{EXCEPTIONS}:{n}"
        fields = [x.strip() for x in line.split("\t")]
        if len(fields) != 4 or not all(fields):
            errors.append(f"{where}: треба 4 непорожні поля через TAB")
            continue
        script, kind, _reason, ref = fields
        if kind not in ("руками", "чекає"):
            errors.append(f"{where}: тип «{kind}» — має бути «руками» або «чекає»")
        if kind == "чекає" and not re.fullmatch(r"#\d+", ref):
            errors.append(f"{where}: «чекає» без номера issue чи PR (#N)")
        if script in listed:
            errors.append(f"{where}: {script} записано двічі")
        if script not in repo.scripts:
            errors.append(f"{where}: скрипта {script} немає — прибери рядок")
            continue
        listed[script] = where
    return listed


def check(repo, show_list):
    if not repo.scripts:
        print("check-callers: жодного скрипта не знайдено — перевіряти нічого", file=sys.stderr)
        return 2

    errors = []
    listed = read_exceptions(repo, errors)
    called = find_callers(repo)
    for script, where in listed.items():
        if script in called:
            errors.append(f"{where}: {script} уже кличе {called[script]} — прибери рядок")
    reachable = find_callers(repo, seeds=listed)
    for script in repo.scripts:
        if script not in reachable:
            errors.append(
                f"{script}: ніхто не кличе. Підключи його, видали або додай рядок у {EXCEPTIONS}"
            )
        if show_list:
            print(f"{script}\t{called.get(script) or reachable.get(script, '—')}")

    for e in errors:
        print(f"✗ {e}", file=sys.stderr)
    if errors:
        return 1
    print(f"✓ check-callers: скриптів {len(repo.scripts)}, винятків {len(listed)}")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[2]))
    ap.add_argument("--list", action="store_true")
    args = ap.parse_args()
    try:
        return check(Repo(args.root), args.list)
    except (OSError, ValueError, TypeError, AttributeError, subprocess.CalledProcessError) as e:
        print(f"check-callers: не вдалося прочитати репозиторій: {e!r}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
