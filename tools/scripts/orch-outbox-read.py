#!/usr/bin/python3 -I
"""orch-outbox-read.py — один файл з теки обміну оркестратора у stdout (S3b′, ADR-044).

ЧОМУ. Двері запису (orch-queue.sh, далі orch-gh.sh) йдуть ПОЗА пісочницею Claude Code:
їм потрібні ключі. Файл, який модель кроку просить відправити, — єдине, що модель
передає дверям. Якби двері брали будь-який шлях, `enqueue ~/.config/hart-app/…`
відправив би ключ App у чергу чи в коментар. Тому файл — лише з ~/outbox, і перевірки
стоять на ВІДКРИТОМУ дескрипторі, а не на шляху (між перевіркою шляху й відкриттям файл
можна підмінити).

ЩО ПЕРЕВІРЯЄ (будь-яке порушення — код 1, у stdout нічого):
  1. аргумент — ім'я файла в outbox: `<ім'я>` або `<outbox>/<ім'я>`, ім'я —
     [A-Za-z0-9][A-Za-z0-9._-]*, без підтек, `..` і прихованих файлів;
  2. outbox відкривається з O_DIRECTORY|O_NOFOLLOW — сама тека не симлінк;
  3. файл відкривається відносно дескриптора теки з O_NOFOLLOW — не симлінк;
  4. fstat дескриптора: звичайний файл, власник — той, хто запускає (orchestrator),
     st_nlink == 1 (жорстке посилання на секрет мало б «чистий» шлях — урок #351),
     читання — з того самого дескриптора, не більше 64 КіБ (більше — відмова).

Повідомлення про відмову не повторюють аргумент моделі (рецензія #357 на bc3fd80, п.1).
Шви для тесту (ORCH_OUTBOX, ORCH_OWNER_UID) діють, лише коли скрипт лежить у /tmp/
(fail closed: копія в libexec, симлінк чи bind-mount шлях — швів немає, рецензія #357).
`-I` у shebang: python не бере PYTHON* змінних і не додає теку скрипта й cwd у sys.path.
"""

import os
import re
import stat
import sys

OUTBOX = "/home/orchestrator/outbox"
MAX = 64 * 1024
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")


def refuse(why: str) -> int:
    print(f"orch-outbox-read: ВІДХИЛЕНО — {why}", file=sys.stderr)
    return 1


def main(argv: list[str]) -> int:
    seams = os.path.realpath(__file__).startswith("/tmp/")
    outbox = (os.environ.get("ORCH_OUTBOX") or OUTBOX) if seams else OUTBOX
    owner = int(os.environ.get("ORCH_OWNER_UID") or os.geteuid()) if seams else os.geteuid()
    if len(argv) != 2:
        return refuse("потрібен рівно один аргумент — файл з outbox")
    arg = argv[1]
    parent, name = os.path.split(arg)
    if parent not in ("", outbox) or not NAME.match(name):
        return refuse(f"аргумент — не ім'я файла прямо в {outbox}")
    try:
        dfd = os.open(outbox, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError as e:
        return refuse(f"тека {outbox}: {e.strerror} (симлінк чи її немає)")
    try:
        try:
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dfd)
        except OSError as e:
            return refuse(f"файл: {e.strerror} (симлінк чи файла немає)")
        try:
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode):
                return refuse("файл: не звичайний файл")
            if st.st_uid != owner:
                return refuse(f"файл: власник uid {st.st_uid}, а не {owner}")
            if st.st_nlink != 1:
                return refuse(f"файл: жорстких посилань {st.st_nlink} — він може бути чужим")
            # Читання до кінця файла (короткий read не обрізає), не більше MAX + 1.
            data = b""
            while len(data) <= MAX:
                chunk = os.read(fd, MAX + 1 - len(data))
                if not chunk:
                    break
                data += chunk
            if len(data) > MAX:
                return refuse(f"файл: більше {MAX} байт")
        finally:
            os.close(fd)
    finally:
        os.close(dfd)
    sys.stdout.buffer.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
