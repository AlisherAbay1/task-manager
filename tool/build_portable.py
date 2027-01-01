"""Собирает программу для Windows в один exe, которому не нужны файлы рядом.

    python tool/build_portable.py [папка готовой сборки]

Без папки сначала запускает `flutter build windows --release`. Результат:
build/SkillTimer-<версия>.exe. Как он работает, см. windows/portable/main.cpp.
"""

import ctypes
import hashlib
import os
import re
import shutil
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LZMS = 5
# Остаются после компоновки, программе не нужны.
SKIPPED = {'.lib', '.exp', '.pdb'}


def compress(data):
    cabinet = ctypes.WinDLL('cabinet', use_last_error=True)
    handle = ctypes.c_void_p()
    size = ctypes.c_size_t()
    source = ctypes.c_char_p(data)

    def check(ok):
        if not ok:
            raise ctypes.WinError(ctypes.get_last_error())

    check(cabinet.CreateCompressor(LZMS, None, ctypes.byref(handle)))
    # Первый вызов без места под ответ только сообщает нужный размер.
    cabinet.Compress(handle, source, ctypes.c_size_t(len(data)), None,
                     ctypes.c_size_t(0), ctypes.byref(size))
    packed = ctypes.create_string_buffer(size.value)
    check(cabinet.Compress(handle, source, ctypes.c_size_t(len(data)), packed,
                           size, ctypes.byref(size)))
    cabinet.CloseCompressor(handle)
    return packed.raw[:size.value]


def pack(folder):
    """id (32 байта), число файлов, для каждого размер, длина пути и путь,
    потом сжатое содержимое всех файлов подряд."""
    files = sorted(
        (p for p in folder.rglob('*')
         if p.is_file() and p.suffix not in SKIPPED),
        key=lambda p: str(p.relative_to(folder)))
    table = struct.pack('<I', len(files))
    for file in files:
        path = str(file.relative_to(folder))
        table += struct.pack('<QI', file.stat().st_size, len(path))
        table += path.encode('utf-16-le')
    content = b''.join(file.read_bytes() for file in files)
    return hashlib.sha256(table + content).digest() + table + compress(content)


def find_cmake():
    if found := shutil.which('cmake'):
        return found
    vswhere = Path(os.environ['ProgramFiles(x86)'],
                   'Microsoft Visual Studio/Installer/vswhere.exe')
    studio = subprocess.check_output(
        [vswhere, '-latest', '-products', '*', '-property',
         'installationPath'], text=True).strip()
    return Path(studio, 'Common7/IDE/CommonExtensions/Microsoft/CMake/CMake',
                'bin/cmake.exe')


def main():
    version = re.search(r'^version: ([\d.]+)',
                        (ROOT / 'pubspec.yaml').read_text('utf-8'),
                        re.M).group(1)
    if len(sys.argv) > 1:
        bundle = Path(sys.argv[1])
    else:
        subprocess.check_call(['flutter', 'build', 'windows', '--release'],
                              cwd=ROOT, shell=True)
        bundle = ROOT / 'build/windows/x64/runner/Release'

    work = ROOT / 'build/portable'
    work.mkdir(parents=True, exist_ok=True)
    (work / 'payload.bin').write_bytes(pack(bundle))
    cmake = find_cmake()
    subprocess.check_call([
        cmake, '-S', ROOT / 'windows/portable', '-B', work / 'cmake',
        '-A', 'x64', f'-DPAYLOAD_DIR={work.as_posix()}',
        f'-DVERSION_COMMAS={version.replace(".", ",")},0',
        f'-DVERSION_TEXT={version}'])
    subprocess.check_call(
        [cmake, '--build', work / 'cmake', '--config', 'Release'])
    result = ROOT / f'build/SkillTimer-{version}.exe'
    shutil.copyfile(work / 'cmake/Release/SkillTimer.exe', result)
    print(f'{result}: {result.stat().st_size / 1e6:.1f} МБ')


if __name__ == '__main__':
    main()
