#!/usr/bin/python3 -I
"""orch-egress.py — єдиний вихід ізольованого agy в мережу: HTTPS лише до серверів Google.

ЧОМУ. Доки orch-agy-jail.sh ділив мережу з хостом, agy бачив увесь інтернет, локальну
мережу, служби на 127.0.0.1 і абстрактні сокети хоста (рецензії #421, № 10 і 12). Тепер у
нього власний простір мережі, де є лише loopback, а назовні веде один файл-сокет:

    agy --HTTPS_PROXY--> 127.0.0.1:3128 (inside) --сокет--> outside --TCP 443--> Google

  outside <сокет> <журнал>          — поза ізоляцією: приймає лише `CONNECT <хост>:443`,
                                       де хост дослівно є в HOSTS; решта — 403.
  inside <сокет> <програма> <арг…>  — усередині: слухає порт, запускає програму, код — її.

TLS не розкривається: видно лише ім'я хоста. Журнал — рядки «дозволено»/«ВІДХИЛЕНО» і хост.

МЕЖА. Дозволені сервери Google — теж чужі сервери: дані, які agy вже бачить (клон, ~/input,
копія логіну), через них винести можна. Закрито решту інтернету, хост і локальну мережу.
"""

import asyncio
import contextlib
import os
import re
import socket
import sys

# Ті самі адреси agy, що в a8_egress_domains ролі a8 (там і причина кожної); рівність списків
# тримає orch-agy-jail.test.sh.
HOSTS = (
    "generativelanguage.googleapis.com",
    "oauth2.googleapis.com",
    "daily-cloudcode-pa.googleapis.com",
    "aicode.googleapis.com",
    "www.googleapis.com",
    "play.googleapis.com",
    "lh3.googleusercontent.com",
)
PORT = 3128
CONNECT = re.compile(rb"CONNECT ([A-Za-z0-9.-]{1,253}):443 HTTP/1\.[01]\r\n")

Reader = asyncio.StreamReader
Writer = asyncio.StreamWriter


LOG_LINES = 2000


async def pipe(reader: Reader, writer: Writer) -> None:
    with contextlib.suppress(OSError):
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
        if writer.can_write_eof():
            writer.write_eof()


async def splice(a: tuple[Reader, Writer], b: tuple[Reader, Writer]) -> None:
    try:
        await asyncio.gather(pipe(a[0], b[1]), pipe(b[0], a[1]))
    finally:
        a[1].close()
        b[1].close()


async def outside(path: str, log_path: str) -> int:
    log = open(log_path, "a", encoding="utf-8", buffering=1)  # noqa: ASYNC230, SIM115 — живе весь виклик
    left = LOG_LINES

    def note(line: str) -> None:
        # Програма всередині може стукати без кінця: журнал не має заповнити диск.
        nonlocal left
        left -= 1
        if left >= 0:
            log.write(f"{line}\n")
        elif left == -1:
            log.write(f"далі не пишемо: понад {LOG_LINES} звернень\n")

    async def handle(reader: Reader, writer: Writer) -> None:
        try:
            head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 30)
        except (OSError, TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
            writer.close()
            return
        match = CONNECT.match(head)
        host = match[1].decode().lower() if match else ""
        if host not in HOSTS:
            # Ім'я пише agy: у журнал іде лише те, що пройшло CONNECT, — без керівних знаків.
            note(f"ВІДХИЛЕНО {host or 'не CONNECT на порт 443'}")
            writer.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
            with contextlib.suppress(OSError):
                await writer.drain()
            writer.close()
            return
        try:
            up = await asyncio.wait_for(asyncio.open_connection(host, 443), 30)
        except (OSError, TimeoutError):
            note(f"НЕДОСЯЖНО {host}")
            writer.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n")
            with contextlib.suppress(OSError):
                await writer.drain()
            writer.close()
            return
        note(f"дозволено {host}")
        writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        await splice((reader, writer), up)

    parent = os.getppid()
    # Без `async with`: його вихід у Python 3.12 чекає на кожне відкрите з'єднання.
    server = await asyncio.start_unix_server(handle, path)
    # Скрипт ізоляції вбили без прибирання (SIGKILL) — посередник не лишається сам.
    while os.getppid() == parent:
        await asyncio.sleep(1)
    server.close()
    return 0


async def inside(path: str, command: list[str]) -> int:
    async def handle(reader: Reader, writer: Writer) -> None:
        try:
            up = await asyncio.open_unix_connection(path)
        except OSError:
            writer.close()
            return
        await splice((reader, writer), up)

    server = await asyncio.start_server(handle, "127.0.0.1", PORT, family=socket.AF_INET)
    url = f"http://127.0.0.1:{PORT}"
    env = {**os.environ, "HTTPS_PROXY": url, "https_proxy": url}
    child = await asyncio.create_subprocess_exec(*command, env=env)
    code = await child.wait()
    server.close()
    return code if code >= 0 else 128 - code


async def main(argv: list[str]) -> int:
    if len(argv) == 3 and argv[0] == "outside":
        return await outside(argv[1], argv[2])
    if len(argv) >= 3 and argv[0] == "inside":
        return await inside(argv[1], argv[2:])
    print("використання: orch-egress.py outside <сокет> <журнал> | inside <сокет> <програма> …", file=sys.stderr)
    return 126


if __name__ == "__main__":
    # os._exit: з'єднання, що лишились після смерті програми, код не затримують.
    result = asyncio.run(main(sys.argv[1:]))
    sys.stdout.flush()
    os._exit(result)
