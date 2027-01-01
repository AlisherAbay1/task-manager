"""Проверяет готовый одиночный exe на живом окне Windows.

    python tool/check_portable.py build/SkillTimer-0.5.1.exe

Программа запускается на временной базе, настоящие данные не трогает. Но если
она уже запущена из %LOCALAPPDATA%\\SkillTimer, проверка её закроет.
"""

import ctypes
import os
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
from ctypes import wintypes
from pathlib import Path

user32 = ctypes.WinDLL('user32', use_last_error=True)
kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
shell32 = ctypes.WinDLL('shell32')
kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.QueryFullProcessImageNameW.argtypes = [
    wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR,
    ctypes.POINTER(wintypes.DWORD)]
kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
user32.PostMessageW.argtypes = [
    wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
EnumProc = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

WM_CLOSE = 0x10
TRAY_MESSAGE = 0x8000 + 1  # WM_APP + 1, см. windows/runner/tray_icon.cpp
NIN_SELECT = 0x400
QUIT = user32.RegisterWindowMessageW('SkillTimerQuit')
TASKBAR_CREATED = user32.RegisterWindowMessageW('TaskbarCreated')
FOLDER = Path(os.environ['LOCALAPPDATA'], 'SkillTimer')


class IconId(ctypes.Structure):
    _fields_ = [('cbSize', wintypes.DWORD), ('hWnd', wintypes.HWND),
                ('uID', wintypes.UINT), ('guid', ctypes.c_byte * 16)]


def has_icon(window):
    icon = IconId(ctypes.sizeof(IconId), window, 1)
    return shell32.Shell_NotifyIconGetRect(
        ctypes.byref(icon), ctypes.byref(wintypes.RECT())) == 0


def image_path(pid):
    handle = kernel32.OpenProcess(0x1000, False, pid)
    if not handle:
        return None
    buffer = ctypes.create_unicode_buffer(1024)
    size = wintypes.DWORD(1024)
    kernel32.QueryFullProcessImageNameW(handle, 0, buffer, ctypes.byref(size))
    kernel32.CloseHandle(handle)
    return Path(buffer.value) if buffer.value else None


def windows():
    """{окно: процесс} программы, запущенной из её папки, и спрятанные тоже."""
    found = {}

    def visit(window, _):
        name = ctypes.create_unicode_buffer(64)
        user32.GetClassNameW(window, name, 64)
        if name.value == 'FLUTTER_RUNNER_WIN32_WINDOW':
            pid = wintypes.DWORD()
            user32.GetWindowThreadProcessId(window, ctypes.byref(pid))
            path = image_path(pid.value)
            if path and path.parent.name == FOLDER.name:
                found[window] = pid.value
        return True

    user32.EnumWindows(EnumProc(visit), 0)
    return found


def wait(what, condition, seconds=20):
    start = time.monotonic()
    while time.monotonic() - start < seconds:
        if result := condition():
            print(f'  {what}: {time.monotonic() - start:.1f} с')
            return result
        time.sleep(0.05)
    raise AssertionError(f'не дождался: {what}')


def on_screen():
    """Заголовки и надписи всех видимых окон, чтобы понять, что помешало."""
    found = []

    def text(window):
        buffer = ctypes.create_unicode_buffer(300)
        user32.GetWindowTextW(window, buffer, 300)
        return buffer.value

    def visit(window, _):
        if user32.IsWindowVisible(window) and text(window):
            found.append(text(window))
            user32.EnumChildWindows(window, EnumProc(
                lambda child, _: found.append('  ' + text(child)) or True), 0)
        return True

    user32.EnumWindows(EnumProc(visit), 0)
    return [line for line in found if line.strip()]


def shown():
    return next((w for w in windows() if user32.IsWindowVisible(w)), None)


def remove(file):
    """Windows отпускает файлы не сразу после закрытия программы."""
    try:
        file.unlink()
        return True
    except PermissionError:
        return False


def write(file, data):
    try:
        file.write_bytes(data)
        return True
    except PermissionError:
        return False


def close_all():
    running = windows()
    for window in running:
        user32.PostMessageW(window, QUIT, 0, 0)
    # Окно исчезает раньше, чем процесс отпускает файлы.
    wait('программа закрылась',
         lambda: not any(image_path(pid) for pid in running.values()))


def main():
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temp:
        # Рядом с программой нет ничего.
        exe = Path(temp, 'Загрузки', 'Навыки.exe')
        exe.parent.mkdir()
        shutil.copyfile(sys.argv[1], exe)
        data = Path(temp, 'база с пробелом')

        def start():
            return subprocess.call([exe, f'--data-dir={data}'], timeout=30)

        print('Первый запуск')
        close_all()
        shutil.rmtree(FOLDER, ignore_errors=True)
        assert start() == 0
        window = wait('окно открылось', shown)
        wait('база создана', lambda: (data / 'skills.db').exists())
        for file in [exe, *FOLDER.rglob('*.exe'), *FOLDER.rglob('*.dll')]:
            # Этих библиотек нет на чистой Windows.
            content = file.read_bytes().upper()
            for name in (b'VCRUNTIME140', b'MSVCP140'):
                assert name + b'.DLL' not in content, f'{file} требует {name}'

        print('Крестик прячет окно к часам')
        wait('значок появился', lambda: has_icon(window))
        user32.PostMessageW(window, WM_CLOSE, 0, 0)
        wait('окно спрятано', lambda: not user32.IsWindowVisible(window))
        time.sleep(2)
        assert window in windows(), 'программа закрылась'
        user32.PostMessageW(window, TRAY_MESSAGE, 0, 1 << 16 | NIN_SELECT)
        wait('щелчок по значку вернул окно',
             lambda: user32.IsWindowVisible(window))

        print('Обновление, когда программа спрятана')
        user32.PostMessageW(window, WM_CLOSE, 0, 0)
        wait('окно спрятано', lambda: not user32.IsWindowVisible(window))
        mark = FOLDER / 'portable.id'
        current = mark.read_bytes()
        mark.write_bytes(bytes(32))
        old = windows()[window]
        assert start() == 0
        wait('старая закрылась, новая открылась',
             lambda: (w := shown()) and windows()[w] != old)
        assert mark.read_bytes() == current

        print('Пропавший файл возвращается')
        close_all()
        wait('файл удалён', lambda: remove(FOLDER / 'flutter_windows.dll'))
        assert start() == 0
        window = wait('окно открылось', shown)

        print('Повторный запуск ничего не распаковывает')
        close_all()
        before = (FOLDER / 'skill_timer.exe').stat().st_mtime_ns
        assert start() == 0
        window = wait('окно открылось', shown)
        assert (FOLDER / 'skill_timer.exe').stat().st_mtime_ns == before

        print('Старый файл не заменяет новую версию')
        close_all()
        installed = FOLDER / 'skill_timer.exe'
        original = installed.read_bytes()
        # Номер версии лежит в exe сразу после этой подписи.
        at = original.index(bytes.fromhex('bd04effe')) + 8
        newer = original[:at + 2] + b'\x63\0' + original[at + 4:]
        wait('номер версии поднят', lambda: write(installed, newer))
        mark.write_bytes(bytes(32))
        assert start() == 0
        window = wait('окно открылось', shown)
        assert installed.read_bytes() == newer, 'новую версию заменили'
        close_all()
        wait('номер версии возвращён', lambda: write(installed, original))
        assert start() == 0
        window = wait('окно открылось', shown)
        assert mark.read_bytes() == current

        print('Крестик прячет окно и после смены масштаба экрана')
        wait('значок появился', lambda: has_icon(window))
        user32.PostMessageW(window, TASKBAR_CREATED, 0, 0)
        time.sleep(1)
        assert has_icon(window), 'значок пропал'
        user32.PostMessageW(window, WM_CLOSE, 0, 0)
        wait('окно спрятано', lambda: not user32.IsWindowVisible(window))
        time.sleep(2)
        assert window in windows(), 'программа закрылась'

        if os.environ.get('CI'):
            # Без отдельной базы: только там, где нет настоящих данных.
            print('Второй запуск открывает спрятанное окно')
            close_all()
            subprocess.check_call([exe], timeout=30)
            window = wait('окно открылось', shown)
            user32.PostMessageW(window, WM_CLOSE, 0, 0)
            wait('окно спрятано', lambda: not user32.IsWindowVisible(window))
            subprocess.check_call([exe], timeout=30)
            wait('окно вернулось', lambda: user32.IsWindowVisible(window))
            assert len(windows()) == 1
        close_all()
    print('Всё работает')


if __name__ == '__main__':
    try:
        main()
    except Exception:
        report = (f'{traceback.format_exc()[-1800:]}\nокна: {windows()}\n'
                  f'на экране: {on_screen()[:30]}')
        # Так причину видно в сводке запуска на GitHub, без входа.
        print('::error::' + report.replace('%', '%25').replace('\n', '%0A'))
        sys.exit(1)
