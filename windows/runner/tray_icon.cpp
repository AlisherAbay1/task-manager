#include "tray_icon.h"

#include <shellapi.h>
#include <windowsx.h>

#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kIconId = 1;
constexpr UINT kOpenCommand = 1;
constexpr UINT kQuitCommand = 2;

// Escaped so that the result does not depend on the source encoding.
// "Навыки", "Открыть", "Выйти"
constexpr const wchar_t kTip[] = L"\u041d\u0430\u0432\u044b\u043a\u0438";
constexpr const wchar_t kOpen[] =
    L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c";
constexpr const wchar_t kQuit[] = L"\u0412\u044b\u0439\u0442\u0438";

// Explorer sends this after a restart, when all icons are gone, but also when
// the scale of the screen changes and they are still there.
UINT TaskbarCreatedMessage() {
  static const UINT message = ::RegisterWindowMessageW(L"TaskbarCreated");
  return message;
}

}  // namespace

TrayIcon::~TrayIcon() {
  Remove();
}

void TrayIcon::Add(HWND window) {
  window_ = window;
  if (icon_ == nullptr) {
    const UINT dpi = ::GetDpiForWindow(window);
    icon_ = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetricsForDpi(SM_CXSMICON, dpi),
        ::GetSystemMetricsForDpi(SM_CYSMICON, dpi), LR_DEFAULTCOLOR));
  }
  // Registered before the first use to recognise the message later.
  TaskbarCreatedMessage();

  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = icon_;
  ::wcscpy_s(data.szTip, kTip);
  // An icon that is already there cannot be added again.
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  visible_ = ::Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
}

void TrayIcon::Remove() {
  if (visible_) {
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kIconId;
    ::Shell_NotifyIconW(NIM_DELETE, &data);
    visible_ = false;
  }
  if (icon_ != nullptr) {
    ::DestroyIcon(icon_);
    icon_ = nullptr;
  }
}

TrayIcon::Action TrayIcon::HandleMessage(UINT message, WPARAM wparam,
                                         LPARAM lparam) {
  if (window_ != nullptr && message == TaskbarCreatedMessage()) {
    Add(window_);
    return Action::kNone;
  }
  if (message != kTrayMessage) {
    return Action::kNone;
  }
  switch (LOWORD(lparam)) {
    case NIN_SELECT:
    case NIN_KEYSELECT:
      return Action::kOpen;
    case WM_CONTEXTMENU:
      return ShowMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
  }
  return Action::kNone;
}

TrayIcon::Action TrayIcon::ShowMenu(int x, int y) {
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, kOpenCommand, kOpen);
  ::AppendMenuW(menu, MF_STRING, kQuitCommand, kQuit);
  ::SetMenuDefaultItem(menu, kOpenCommand, FALSE);
  // Without this the menu would stay open after a click elsewhere.
  ::SetForegroundWindow(window_);
  const int command = ::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, x, y, window_,
      nullptr);
  ::DestroyMenu(menu);
  switch (command) {
    case kOpenCommand:
      return Action::kOpen;
    case kQuitCommand:
      return Action::kQuit;
  }
  return Action::kNone;
}
