// The one-file edition. The whole application is packed inside; it is unpacked
// into %LOCALAPPDATA%\SkillTimer on the first start and after an update, and is
// started from there. The folder is always the same, so that a shortcut or a
// pinned icon keeps working.

#include <windows.h>

#include <compressapi.h>
#include <shellapi.h>
#include <shlobj.h>

#include <cstdint>
#include <cstring>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {

constexpr wchar_t kTitle[] = L"Навыки";
constexpr wchar_t kExe[] = L"skill_timer.exe";
// Holds the id of the unpacked application. Written last.
constexpr wchar_t kIdFile[] = L"portable.id";
constexpr size_t kIdSize = 32;

struct PackedFile {
  std::wstring path;
  uint64_t size;
};

// See pack() in tool/build_portable.py.
struct Payload {
  std::string id;
  std::vector<PackedFile> files;
  const uint8_t* compressed;
  size_t compressed_size;
};

struct Error {
  std::wstring text;
  DWORD code;
};

[[noreturn]] void Fail(const std::wstring& text) {
  throw Error{text, ::GetLastError()};
}

struct HandleCloser {
  HANDLE handle;
  ~HandleCloser() {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle);
    }
  }
};

template <typename T>
T Take(const uint8_t*& at) {
  T value;
  std::memcpy(&value, at, sizeof(value));
  at += sizeof(value);
  return value;
}

Payload ReadPayload() {
  HRSRC resource = ::FindResourceW(nullptr, MAKEINTRESOURCEW(1), RT_RCDATA);
  HGLOBAL loaded = resource ? ::LoadResource(nullptr, resource) : nullptr;
  if (loaded == nullptr) {
    Fail(L"Файл программы повреждён, скачай его заново.");
  }
  const auto* begin = static_cast<const uint8_t*>(::LockResource(loaded));
  const uint8_t* at = begin;

  Payload payload;
  payload.id.assign(reinterpret_cast<const char*>(at), kIdSize);
  at += kIdSize;
  const auto count = Take<uint32_t>(at);
  for (uint32_t i = 0; i < count; ++i) {
    PackedFile file;
    file.size = Take<uint64_t>(at);
    const auto length = Take<uint32_t>(at);
    file.path.resize(length);
    std::memcpy(file.path.data(), at, length * sizeof(wchar_t));
    at += length * sizeof(wchar_t);
    payload.files.push_back(std::move(file));
  }
  payload.compressed = at;
  payload.compressed_size =
      ::SizeofResource(nullptr, resource) - static_cast<size_t>(at - begin);
  return payload;
}

std::wstring FindFolder() {
  wchar_t* path = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                    nullptr, &path))) {
    Fail(L"Не нашёл папку для программы.");
  }
  std::wstring folder = std::wstring(path) + L"\\SkillTimer\\";
  ::CoTaskMemFree(path);
  return folder;
}

bool IsUnpacked(const Payload& payload, const std::wstring& folder) {
  HandleCloser file{::CreateFileW((folder + kIdFile).c_str(), GENERIC_READ,
                                  FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0,
                                  nullptr)};
  char id[kIdSize];
  DWORD read = 0;
  if (file.handle == INVALID_HANDLE_VALUE ||
      !::ReadFile(file.handle, id, kIdSize, &read, nullptr) ||
      read != kIdSize || std::memcmp(id, payload.id.data(), kIdSize) != 0) {
    return false;
  }
  // Something could have been deleted since, for example by an antivirus.
  for (const PackedFile& packed : payload.files) {
    WIN32_FILE_ATTRIBUTE_DATA data;
    if (!::GetFileAttributesExW((folder + packed.path).c_str(),
                                GetFileExInfoStandard, &data) ||
        ((static_cast<uint64_t>(data.nFileSizeHigh) << 32) |
         data.nFileSizeLow) != packed.size) {
      return false;
    }
  }
  return true;
}

// The first three numbers of the version of a program, 0 if there is none.
uint64_t ReadVersion(const std::wstring& exe) {
  DWORD unused = 0;
  const DWORD size = ::GetFileVersionInfoSizeW(exe.c_str(), &unused);
  std::vector<uint8_t> data(size);
  VS_FIXEDFILEINFO* info = nullptr;
  UINT length = 0;
  if (size == 0 ||
      !::GetFileVersionInfoW(exe.c_str(), 0, size, data.data()) ||
      !::VerQueryValueW(data.data(), L"\\", reinterpret_cast<void**>(&info),
                        &length) ||
      length < sizeof(*info)) {
    return 0;
  }
  return static_cast<uint64_t>(info->dwFileVersionMS) << 16 |
         HIWORD(info->dwFileVersionLS);
}

// An old file left in the downloads folder must not undo an update.
bool IsNewerInstalled(const std::wstring& folder) {
  // Without the id the folder is not a complete application.
  if (::GetFileAttributesW((folder + kIdFile).c_str()) ==
      INVALID_FILE_ATTRIBUTES) {
    return false;
  }
  wchar_t self[MAX_PATH * 4];
  const DWORD length = ::GetModuleFileNameW(nullptr, self, ARRAYSIZE(self));
  if (length == 0 || length >= ARRAYSIZE(self)) return false;
  return ReadVersion(folder + kExe) > ReadVersion(self);
}

// Windows does not allow writing to a program that is running.
bool IsRunning(const std::wstring& exe) {
  HandleCloser file{::CreateFileW(exe.c_str(), GENERIC_WRITE, FILE_SHARE_READ,
                                  nullptr, OPEN_EXISTING, 0, nullptr)};
  if (file.handle != INVALID_HANDLE_VALUE) {
    return false;
  }
  const DWORD error = ::GetLastError();
  return error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND;
}

// The path without links: the profile may be moved to another disk.
std::wstring ResolvePath(const std::wstring& path) {
  HandleCloser file{::CreateFileW(
      path.c_str(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      nullptr, OPEN_EXISTING, 0, nullptr)};
  wchar_t resolved[MAX_PATH * 4];
  const DWORD length = ::GetFinalPathNameByHandleW(
      file.handle, resolved, ARRAYSIZE(resolved), FILE_NAME_NORMALIZED);
  if (length == 0 || length >= ARRAYSIZE(resolved)) return path;
  constexpr std::wstring_view kPrefix = L"\\\\?\\";
  std::wstring_view view(resolved, length);
  if (view.substr(0, kPrefix.size()) == kPrefix) {
    view.remove_prefix(kPrefix.size());
  }
  return std::wstring(view);
}

// Asks the running copies to close the way the "Quit" menu item does.
void AskToQuit(const std::wstring& path) {
  const std::wstring exe = ResolvePath(path);
  ::EnumWindows(
      [](HWND window, LPARAM param) -> BOOL {
        wchar_t name[64];
        if (::GetClassNameW(window, name, ARRAYSIZE(name)) == 0 ||
            std::wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) {
          return TRUE;
        }
        DWORD id = 0;
        ::GetWindowThreadProcessId(window, &id);
        HandleCloser process{
            ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id)};
        wchar_t running[MAX_PATH * 4];
        DWORD length = ARRAYSIZE(running);
        if (process.handle != nullptr &&
            ::QueryFullProcessImageNameW(process.handle, 0, running,
                                         &length) &&
            ::_wcsicmp(ResolvePath(running).c_str(),
                       reinterpret_cast<const wchar_t*>(param)) == 0) {
          ::PostMessageW(window, ::RegisterWindowMessageW(L"SkillTimerQuit"),
                         0, 0);
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(exe.c_str()));
}

void WriteTo(const std::wstring& path, const void* data, size_t size) {
  // Windows releases the files of a closed program with a delay, and an
  // antivirus may hold them for a moment too.
  HANDLE handle = INVALID_HANDLE_VALUE;
  for (int attempt = 0; attempt < 100; ++attempt) {
    handle = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                           CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (handle != INVALID_HANDLE_VALUE) break;
    ::Sleep(100);
  }
  HandleCloser file{handle};
  DWORD written = 0;
  if (handle == INVALID_HANDLE_VALUE ||
      !::WriteFile(handle, data, static_cast<DWORD>(size), &written,
                   nullptr)) {
    Fail(L"Не удалось записать файл " + path);
  }
}

void Unpack(const Payload& payload, const std::wstring& folder) {
  size_t total = 0;
  for (const PackedFile& file : payload.files) {
    total += static_cast<size_t>(file.size);
  }
  std::vector<uint8_t> data(total);
  DECOMPRESSOR_HANDLE decompressor = nullptr;
  SIZE_T unpacked = 0;
  const bool ok =
      ::CreateDecompressor(COMPRESS_ALGORITHM_LZMS, nullptr, &decompressor) &&
      ::Decompress(decompressor, payload.compressed, payload.compressed_size,
                   data.data(), total, &unpacked) &&
      unpacked == total;
  if (decompressor != nullptr) ::CloseDecompressor(decompressor);
  if (!ok) Fail(L"Файл программы повреждён, скачай его заново.");

  // From here to the last line the folder is not a complete application.
  ::DeleteFileW((folder + kIdFile).c_str());
  size_t at = 0;
  for (const PackedFile& file : payload.files) {
    const std::wstring path = folder + file.path;
    ::SHCreateDirectoryExW(nullptr, path.substr(0, path.rfind(L'\\')).c_str(),
                           nullptr);
    WriteTo(path, data.data() + at, static_cast<size_t>(file.size));
    at += static_cast<size_t>(file.size);
  }
  WriteTo(folder + kIdFile, payload.id.data(), kIdSize);
}

void Start(const std::wstring& folder, const wchar_t* arguments) {
  const std::wstring exe = folder + kExe;
  std::wstring command = L"\"" + exe + L"\" " + arguments;
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  if (!::CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE, 0,
                        nullptr, folder.c_str(), &startup, &process)) {
    Fail(L"Не удалось запустить " + exe);
  }
  // Otherwise the window could open behind the others.
  ::AllowSetForegroundWindow(process.dwProcessId);
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
}

void Run(const wchar_t* arguments) {
  // A double click too many starts two copies: the second one waits here and
  // finds everything unpacked.
  HandleCloser mutex{
      ::CreateMutexW(nullptr, FALSE, L"Local\\SkillTimerUnpacking")};
  ::WaitForSingleObject(mutex.handle, INFINITE);

  const Payload payload = ReadPayload();
  const std::wstring folder = FindFolder();
  if (!IsUnpacked(payload, folder) && !IsNewerInstalled(folder)) {
    const std::wstring exe = folder + kExe;
    if (IsRunning(exe)) {
      AskToQuit(exe);
      for (int i = 0; i < 100 && IsRunning(exe); ++i) ::Sleep(100);
      if (IsRunning(exe)) {
        ::SetLastError(0);
        Fail(
            L"Программа уже запущена, и обновить её не получилось. Закрой её "
            L"через значок возле часов: правая кнопка, «Выйти». Потом открой "
            L"этот файл ещё раз.");
      }
    }
    Unpack(payload, folder);
  }
  Start(folder, arguments);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE,
                      _In_ wchar_t* arguments, _In_ int) {
  try {
    Run(arguments);
    return EXIT_SUCCESS;
  } catch (const Error& error) {
    std::wstring text = error.text;
    if (error.code != 0) {
      text += L"\n\nКод ошибки: " + std::to_wstring(error.code);
    }
    ::MessageBoxW(nullptr, text.c_str(), kTitle, MB_OK | MB_ICONERROR);
  } catch (const std::exception&) {
    ::MessageBoxW(nullptr, L"Не хватило памяти, чтобы распаковать программу.",
                  kTitle, MB_OK | MB_ICONERROR);
  }
  return EXIT_FAILURE;
}
