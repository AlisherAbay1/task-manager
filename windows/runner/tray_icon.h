#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

// The icon next to the clock that keeps the application reachable while its
// window is closed.
class TrayIcon {
 public:
  enum class Action { kNone, kOpen, kQuit };

  TrayIcon() = default;
  ~TrayIcon();

  TrayIcon(const TrayIcon&) = delete;
  TrayIcon& operator=(const TrayIcon&) = delete;

  // Shows the icon; |window| gets its messages.
  void Add(HWND window);
  void Remove();

  // False when Windows has no place for the icon, so that the window must not
  // be hidden.
  bool is_visible() const { return visible_; }

  // Returns what the user has chosen if |message| came from the icon.
  Action HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  Action ShowMenu(int x, int y);

  HWND window_ = nullptr;
  HICON icon_ = nullptr;
  bool visible_ = false;
};

#endif  // RUNNER_TRAY_ICON_H_
