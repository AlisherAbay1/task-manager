"""Проверяет программу на запущенном эмуляторе Android от начала до конца.

    flutter build apk --release --target-platform android-x64 \
        --dart-define=SYNC_SERVER=http://10.0.2.2:8791
    python3 tool/check_phone.py <файл.apk> <папка для снимков>

Google здесь заменяет сервер на этом же компьютере, а человека команды adb.
Самое важное, что тут проверяется, в обычных тестах не увидеть: как программа
живёт после того, как Android её выгрузил.
"""

import copy
import gzip
import hashlib
import json
import re
import subprocess
import sys
import threading
import time
import traceback
import urllib.parse
import uuid
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

APP = "com.skilltimer.skill_timer"
PORT = 8791
apk, out = sys.argv[1], Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)


class FakeGoogle(BaseHTTPRequestHandler):
    """Вход и скрытая папка на Диске."""

    files = {}  # id -> [имя, содержимое]

    def log_message(self, *args):
        pass

    def reply(self, body, status=200):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def describe(self, id):
        name, content = self.files[id]
        return {"id": id, "name": name, "md5Checksum": hashlib.md5(content).hexdigest()}

    def handle_any(self):
        path = urllib.parse.urlparse(self.path).path
        body = self.rfile.read(int(self.headers.get("content-length", 0)))
        if path == "/token":
            form = urllib.parse.parse_qs(body.decode())
            if form.get("refresh_token") != ["refresh-value"]:
                return self.reply({"error": "invalid_grant"}, 400)
            return self.reply({"access_token": "access", "expires_in": 3599})
        if self.headers.get("authorization") != "Bearer access":
            return self.reply({"error": {"errors": [{"reason": "authError"}]}}, 401)
        id = path.rsplit("/", 1)[-1]
        if self.command == "GET":
            if id == "files":
                return self.reply({"files": [self.describe(i) for i in list(self.files)]})
            return self.reply(self.files[id][1])
        if self.command == "POST":
            mark = body[: body.index(b"\r\n")]
            parts = [p.split(b"\r\n\r\n", 1)[1] for p in body.split(b"\r\n" + mark)[:2]]
            id = f"file{len(self.files) + 1}"
            self.files[id] = [json.loads(parts[0])["name"], parts[1]]
        else:
            self.files[id][1] = body
        self.reply(self.describe(id))

    do_GET = do_POST = do_PATCH = handle_any


def adb(*args, check=True, binary=False):
    done = subprocess.run(["adb", *args], capture_output=True, timeout=120)
    if check and done.returncode:
        raise RuntimeError(f"adb {args}: {done.stderr.decode()} {done.stdout.decode()}")
    return done.stdout if binary else done.stdout.decode(errors="replace")


def shell(command, check=True):
    return adb("shell", command, check=check)


def wait(what, probe, seconds=30):
    """Ждёт, пока [probe] вернёт что-нибудь истинное."""
    end = time.time() + seconds
    while True:
        value = probe()
        if value:
            return value
        if time.time() > end:
            raise AssertionError(f"не дождались: {what}")
        time.sleep(0.5)


def shot(name):
    (out / f"{name}.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))


def screen():
    """Всё, что сейчас на экране: пары (текст, середина)."""
    text = adb("exec-out", "uiautomator", "dump", "/dev/tty", check=False)
    end = text.rfind("</hierarchy>")
    if end < 0:
        return []
    root = ET.fromstring(text[text.index("<?xml") : end + len("</hierarchy>")])
    found = []
    for node in root.iter("node"):
        label = " ".join(filter(None, [node.get("text"), node.get("content-desc")]))
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
        if label and x2 > x1 and y2 > y1:
            found.append((label, ((x1 + x2) // 2, (y1 + y2) // 2)))
    return found


def see(text, seconds=40):
    """Координаты надписи. Точное совпадение важнее частичного."""

    def probe():
        labels = screen()
        exact = [at for label, at in labels if label.strip().lower() == text.lower()]
        return (exact or [at for label, at in labels if text.lower() in label.lower()])[-1:]

    try:
        return wait(f"«{text}» на экране", probe, seconds)[0]
    except AssertionError:
        print("на экране:", [label for label, _ in screen()])
        raise


def tap(text, seconds=40):
    x, y = see(text, seconds)
    shell(f"input tap {x} {y}")
    time.sleep(1)


def open_app():
    shell(f"monkey -p {APP} -c android.intent.category.LAUNCHER 1")
    time.sleep(3)


def home():
    shell("input keyevent HOME")
    time.sleep(2)


def shade(opened=True):
    shell("cmd statusbar " + ("expand-notifications" if opened else "collapse"))
    time.sleep(2)


def pid():
    return shell(f"pidof {APP}", check=False).strip()


def kill():
    """Выгружает программу так же, как Android при нехватке памяти."""

    def probe():
        shell(f"am kill {APP}")
        time.sleep(1)
        return not pid()

    wait("Android выгрузил программу", probe)


def notification():
    """Уведомление программы, как его знает Android, или пустая строка."""
    text = shell("dumpsys notification --noredact")
    current = text.split("Notification List:")[-1].split("Snoozed")[0]
    for record in current.split("NotificationRecord(")[1:]:
        if f"pkg={APP}" in record.split("\n")[0]:
            return record
    return ""


def snapshots():
    """Снимки данных на «Диске»: имя файла -> содержимое."""
    return {
        name: json.loads(gzip.decompress(content))
        for name, content in FakeGoogle.files.values()
    }


def entries():
    """Занятия, которые телефон отправил."""
    for name, data in snapshots().items():
        if name != "device-other.json.gz":
            return [e for e in data["entries"] if not e["deleted"]]
    return []


def seconds_of(entry):
    return (entry["end_at"] - entry["start_at"]) / 1000


def phone_time():
    return float(shell("date +%s.%N"))


step_count = 0


def step(title):
    global step_count
    step_count += 1
    print(f"[{time.strftime('%H:%M:%S')}] {step_count}. {title}", flush=True)


def scenario():
    step("первый запуск")
    adb("install", "-r", apk)
    open_app()
    see("Чем хочешь заниматься?")
    shot("01-first-start")

    step("навык и таймер")
    tap("Создать навык")
    shell("input text Music")
    time.sleep(1)
    tap("Создать")
    tap("Начать: Music")
    started = phone_time()
    tap("Allow")
    time.sleep(2)
    shot("02-running")
    note = wait("уведомление", notification)
    assert "Music" in note and "showChronometer=Boolean (true)" in note, note
    assert note.count("Завершить") and note.count("Пауза"), note

    step("кнопки в шторке")
    home()
    shade()
    see("Завершить")
    shot("03-shade")
    tap("Пауза")
    see("Продолжить")
    wait("пауза", lambda: "Пауза, прошло" in notification())
    shot("04-shade-paused")
    paused = phone_time()
    time.sleep(5)
    tap("Продолжить")
    wait("таймер идёт", lambda: "showChronometer=Boolean (true)" in notification())
    resumed = phone_time()
    shade(False)

    step("подключение кодом")
    open_app()
    tap("Синхронизация: не подключена")
    shot("05-join")
    tap("Ввести код вручную")
    shell("input text 'skills1|client|secret|refresh-value'")
    time.sleep(1)
    tap("Подключить")
    see("Всё сохранено на Диске")
    shot("06-connected")
    first = wait("первое занятие на Диске", entries)
    assert len(first) == 1, first
    assert abs(seconds_of(first[0]) - (paused - started)) < 15, (first, started, paused)

    step("занятие с другого устройства")
    name, data = next(iter(snapshots().items()))
    other = copy.deepcopy(data)
    entry = copy.deepcopy(first[0])
    entry["id"] = str(uuid.uuid4())
    entry["end_at"] = first[0]["start_at"] - 1000
    entry["start_at"] = entry["end_at"] - 47 * 60000
    other["entries"] = [entry]
    FakeGoogle.files["other"] = [
        "device-other.json.gz",
        gzip.compress(json.dumps(other).encode()),
    ]
    tap("Синхронизировать")
    time.sleep(3)
    shell("input keyevent BACK")
    see("47 мин")
    shot("07-other-device")

    step("программу выгрузили, а таймер идёт")
    home()
    kill()
    time.sleep(5)
    assert notification(), "уведомление пропало вместе с программой"
    shade()
    shot("08-shade-killed")
    x, y = see("Завершить")
    assert not pid(), "программа не должна работать"
    shell(f"input tap {x} {y}")
    stopped = phone_time()
    wait("уведомление убрано", lambda: not notification())
    second = wait(
        "занятие ушло без открытия программы",
        lambda: [e for e in entries() if e["end_at"] / 1000 > resumed],
    )
    assert len(second) == 1, second
    assert abs(seconds_of(second[0]) - (stopped - resumed)) < 5, (
        second,
        resumed,
        stopped,
    )
    shade(False)

    step("экран после пробуждения без экрана")
    open_app()
    see("Начать: Music")
    shot("09-after-wake")

    step("занятие без сети")
    shell("svc wifi disable; svc data disable")
    time.sleep(3)
    tap("Начать: Music")
    time.sleep(4)
    tap("Завершить")
    offline = phone_time()
    see("ждёт отправки", 60)
    shot("10-offline")
    home()
    kill()
    known = len(entries())
    shell("svc wifi enable; svc data enable")
    back = time.time()
    try:
        wait("отправка сама собой", lambda: len(entries()) > known, 90)
        print(f"  ушло само через {time.time() - back:.0f} с после появления сети")
    except AssertionError:
        print(shell(f"dumpsys jobscheduler {APP}")[:4000])
        raise
    assert max(e["end_at"] for e in entries()) / 1000 <= offline + 1

    step("вход зашифрован")
    adb("root")
    time.sleep(3)
    adb("wait-for-device")
    stored = shell(f"cat /data/data/{APP}/shared_prefs/secret.xml")
    assert "google" in stored and "refresh-value" not in stored, stored
    leaked = shell(f"grep -rl refresh-value /data/data/{APP}", check=False).strip()
    assert not leaked, leaked

    step("тёмная тема, поворот и крупный шрифт")
    shell("cmd uimode night yes")
    open_app()
    see("Начать: Music")
    shot("11-dark")
    shell("cmd uimode night no; settings put system font_scale 1.3")
    time.sleep(3)
    shot("12-big-font")
    shell("settings put system accelerometer_rotation 0")
    shell("settings put system user_rotation 1; settings put system font_scale 1.0")
    time.sleep(3)
    shot("13-landscape")


def main():
    server = ThreadingHTTPServer(("127.0.0.1", PORT), FakeGoogle)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    shell("logcat -c", check=False)
    failed = False
    try:
        scenario()
    except Exception:
        failed = True
        traceback.print_exc(file=sys.stdout)
        shot("99-failed")
    log = adb("logcat", "-d", check=False)
    (out / "logcat.txt").write_text(log, encoding="utf-8")
    crashes = [
        line
        for line in log.splitlines()
        if re.search(r"FATAL EXCEPTION|E flutter\s*:|ANR in " + APP, line)
    ]
    print("\n".join(["ошибки в журнале:", *crashes[:20]]) if crashes else "журнал чистый")
    sys.exit(failed or bool(crashes))


main()
