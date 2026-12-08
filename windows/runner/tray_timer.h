#ifndef RUNNER_TRAY_TIMER_H_
#define RUNNER_TRAY_TIMER_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <shellapi.h>

#include <memory>
#include <string>
#include <vector>

// The running task timer in the notification area (docs/menu-bar-timer.md).
//
// Dart decides everything, on `invoice_ninja/menu_bar_timer`. It sends what the
// icon shows (`tray`); a click asks it for the menu (`menu`), which is drawn
// here, and the row chosen goes back (`chosen`).
class TrayTimer {
 public:
  TrayTimer(flutter::BinaryMessenger* messenger, HWND main_window);
  ~TrayTimer();

  TrayTimer(const TrayTimer&) = delete;
  TrayTimer& operator=(const TrayTimer&) = delete;

  // The main window is being closed. True when it was hidden instead: a timer
  // is running, and this is where it shows.
  bool HideInsteadOfClosing();

  // Flutter asks Dart before it closes the app's last window, and counts this
  // one unless it is owned: to be so just while a close is handled, since an
  // owned window brings its owner forward with its menu.
  void SetOwned(bool owned);

  // Windows, or an installer, is ending the app: the next close is meant.
  void EndSession() { quitting_ = true; }

 private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam);

  void Update(const flutter::EncodableMap& state);
  void AddOrModify();
  // Shows the main window again if it was hidden and there is no icon left to
  // bring it back by.
  void ShowIfStranded();
  void Remove();
  HICON LoadMood();

  void AskForMenu(POINT at);
  void ShowMenu();
  HMENU BuildMenu(const flutter::EncodableList& rows,
                  std::vector<std::string>* keys);

  void ShowMainWindow();

  // A window of its own, never shown. The menu's owner has to be brought to the
  // front to close it on a click elsewhere, and the main window would come too.
  HWND window_ = nullptr;
  HWND main_window_;
  std::unique_ptr<flutter::MethodChannel<>> channel_;

  bool visible_ = false;
  bool added_ = false;
  bool keeps_running_ = false;
  bool hidden_main_ = false;
  bool quitting_ = false;
  bool menu_open_ = false;
  bool rtl_ = false;
  // The menu to show, and where.
  flutter::EncodableList rows_;
  POINT menu_at_ = {};
  HPOWERNOTIFY display_ = nullptr;
  // False once this has gone, for what may outlast it: a menu still open, an
  // answer still to come.
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  std::string mood_ = "asleep";
  std::wstring tip_;
  HICON icon_ = nullptr;
  UINT taskbar_created_ = 0;
};

#endif  // RUNNER_TRAY_TIMER_H_
