#include "flutter_window.h"

#include "global_hotkey_keys.h"

#include <optional>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <flutter/method_result_functions.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Dart, asked whether the window may close, has answered: wparam says what.
UINT CloseAnswerMessage() {
  static const UINT message =
      ::RegisterWindowMessageW(L"InvoiceNinjaCloseAnswer");
  return message;
}

constexpr UINT_PTR kCloseTimer = 0x494E;
constexpr UINT kCloseTimeoutMs = 3000;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Mirror the macOS runner: let Flutter drive the native window theme. Dart
  // pushes the app's resolved brightness here whenever the theme changes.
  //
  // Only `brightness` is read, and now for a stronger reason than "macOS-only".
  // With the custom frame the caption is GONE, so DWMWA_CAPTION_COLOR and
  // DWMWA_TEXT_COLOR have nothing left to paint — `titleHex` is structurally
  // dead on Windows, not merely unused. What survives is the 1-px DWM border,
  // and ApplyImmersiveDarkMode below matches its brightness to the app's.
  //
  // `borderHex` IS used: DWMWA_BORDER_COLOR paints that 1-px border. The DWM
  // default is the user's system accent while the window is focused, so a dark
  // accent frames a light app in a dark line. Losing the accent-on-focus
  // affordance is the price; matching the app is worth more, because the border
  // is the only chrome the OS still draws for us.
  theme_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(),
      "invoice_ninja/native_window_theme",
      &flutter::StandardMethodCodec::GetInstance());
  theme_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() != "apply") {
          result->NotImplemented();
          return;
        }
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (args != nullptr) {
          // Optional and applied first, so a runner newer than the Dart side
          // still styles the caption from `brightness` below.
          const auto border = args->find(flutter::EncodableValue("borderHex"));
          if (border != args->end()) {
            if (const auto* hex = std::get_if<std::string>(&border->second)) {
              SetBorderColor(*hex);
            }
          }
          const auto it = args->find(flutter::EncodableValue("brightness"));
          if (it != args->end()) {
            if (const auto* brightness =
                    std::get_if<std::string>(&it->second)) {
              SetThemeBrightness(*brightness == "dark");
              result->Success();
              return;
            }
          }
        }
        result->Error("bad_args", "expected a 'brightness' string");
      });

  // How long the keyboard and mouse have been idle, for the timer's "You
  // were away" prompt (docs/idle-detection.md): GetLastInputInfo says only
  // when the last input was, for this session, never what it was. The
  // channel every desktop answers; automatic timesheets will add to it.
  activity_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "invoice_ninja/activity",
      &flutter::StandardMethodCodec::GetInstance());
  activity_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "idleSeconds") {
      result->NotImplemented();
      return;
    }
    LASTINPUTINFO info{};
    info.cbSize = sizeof(info);
    if (!::GetLastInputInfo(&info)) {
      result->Success();
      return;
    }
    // dwTime is a 32-bit tick count; the difference wraps correctly in
    // 32 bits even after GetTickCount's 49.7-day rollover.
    const DWORD idle_ms = ::GetTickCount() - info.dwTime;
    result->Success(flutter::EncodableValue(idle_ms / 1000.0));
  });

  // Desktop-wide shortcuts (docs/global-hotkeys.md): Dart hands over the
  // chords with `register`, a WM_HOTKEY goes back as `pressed`.
  hotkeys_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "invoice_ninja/hotkeys",
      &flutter::StandardMethodCodec::GetInstance());
  hotkeys_channel_->SetMethodCallHandler([this](const auto& call,
                                                auto result) {
    if (call.method_name() != "register") {
      result->NotImplemented();
      return;
    }
    UnregisterHotkeys();
    flutter::EncodableMap answer;
    answer[flutter::EncodableValue("supported")] = flutter::EncodableValue(true);
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    const flutter::EncodableList* list = nullptr;
    if (args != nullptr) {
      auto found = args->find(flutter::EncodableValue("hotkeys"));
      if (found != args->end()) {
        list = std::get_if<flutter::EncodableList>(&found->second);
      }
    }
    int id = 1;
    if (list != nullptr) {
      for (const auto& item : *list) {
        const auto* map = std::get_if<flutter::EncodableMap>(&item);
        if (map == nullptr) continue;
        auto text = [map](const char* name) -> std::string {
          auto it = map->find(flutter::EncodableValue(name));
          if (it == map->end()) return std::string();
          const auto* value = std::get_if<std::string>(&it->second);
          return value != nullptr ? *value : std::string();
        };
        auto flag = [map](const char* name) {
          auto it = map->find(flutter::EncodableValue(name));
          if (it == map->end()) return false;
          const auto* value = std::get_if<bool>(&it->second);
          return value != nullptr && *value;
        };
        const std::string action = text("action");
        if (action.empty()) continue;
        const uint32_t vk = NinjaHotkeyVirtualKey(text("key"));
        const bool ok =
            vk != 0 &&
            ::RegisterHotKey(GetHandle(), id,
                             NinjaHotkeyModifiers(flag("ctrl"), flag("alt"),
                                                  flag("shift"), flag("meta")),
                             vk);
        if (ok) hotkey_actions_[id] = action;
        answer[flutter::EncodableValue(action)] = flutter::EncodableValue(ok);
        ++id;
      }
    }
    result->Success(flutter::EncodableValue(answer));
  });

  // Drives the app-painted title bar. The window has no OS caption once the
  // custom frame is on, so every affordance a caption provided is routed back
  // here. Window mechanics stay in Win32Window; this is only the adapter.
  window_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(),
      "invoice_ninja/native_window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        const std::string& method = call.method_name();
        if (method == "startDrag") {
          BeginDrag();
          result->Success();
        } else if (method == "minimize") {
          Minimize();
          result->Success();
        } else if (method == "toggleMaximize" || method == "doubleClick") {
          // Windows has no per-user title-bar double-click setting to honour,
          // unlike macOS's AppleActionOnDoubleClick — maximize is the action.
          ToggleMaximize();
          result->Success();
        } else if (method == "close") {
          RequestClose();
          result->Success();
        } else if (method == "showSystemMenu") {
          // No coordinates on the wire — ShowSystemMenu anchors on the cursor.
          ShowSystemMenu();
          result->Success();
        } else if (method == "setWindowButtonsHidden") {
          // No native buttons exist here — the cluster is Flutter's own, so
          // hiding it is a Dart-side concern. Succeed rather than returning
          // NotImplemented, or the Debug Panel logs an error on every toggle.
          result->Success();
        } else if (method == "windowChrome") {
          result->Success(flutter::EncodableValue(WindowChromePayload()));
        } else if (method == "setContentSize") {
          double width = 0;
          double height = 0;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            const auto iw = args->find(flutter::EncodableValue("width"));
            const auto ih = args->find(flutter::EncodableValue("height"));
            if (iw != args->end()) {
              if (const auto* v = std::get_if<double>(&iw->second)) width = *v;
            }
            if (ih != args->end()) {
              if (const auto* v = std::get_if<double>(&ih->second)) height = *v;
            }
          }
          double out_width = 0;
          double out_height = 0;
          SetContentSize(width, height, &out_width, &out_height);
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("width"),
               flutter::EncodableValue(out_width)},
              {flutter::EncodableValue("height"),
               flutter::EncodableValue(out_height)},
          }));
        } else {
          result->NotImplemented();
        }
      });

  spell_checker_ =
      std::make_unique<SpellChecker>(flutter_controller_->engine()->messenger());
  receipt_ocr_ = std::make_unique<ReceiptOcr>(
      flutter_controller_->engine()->messenger(), GetHandle());
  hang_watchdog_ = std::make_unique<HangWatchdog>(
      flutter_controller_->engine()->messenger(), GetHandle());
  tray_timer_ = std::make_unique<TrayTimer>(
      flutter_controller_->engine()->messenger(), GetHandle());

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

flutter::EncodableMap FlutterWindow::WindowChromePayload() {
  return flutter::EncodableMap{
      // No Windows fullscreen mechanism yet — see docs/desktop-window-state.md.
      {flutter::EncodableValue("fullscreen"), flutter::EncodableValue(false)},
      {flutter::EncodableValue("maximized"),
       flutter::EncodableValue(IsWindowMaximized())},
      {flutter::EncodableValue("active"),
       flutter::EncodableValue(IsWindowFocused())},
      // False when the kill switch declined the custom frame. Dart draws no
      // band of its own in that case, so the stock caption is the only chrome
      // rather than a second one underneath it.
      {flutter::EncodableValue("customFrame"),
       flutter::EncodableValue(custom_frame())},
      // Explicit zero, and it has to be explicit: WindowChrome.fromMap falls
      // back to the macOS default of 70 when the KEY IS ABSENT, and only
      // preserves a zero that was actually sent. No native buttons float over
      // this window's content — Flutter draws its own, trailing.
      {flutter::EncodableValue("buttonsTrailingX"),
       flutter::EncodableValue(0.0)},
      // Deliberately no `captionHeight`: Dart owns the band height here
      // (kAppTitleBarHeight). There is no OS titlebar left to measure once the
      // frame is custom, and reporting it would make the first frame lay out at
      // one height and the second at another.
  };
}

bool FlutterWindow::CanPublishWindowChrome() {
  return window_channel_ != nullptr;
}

void FlutterWindow::OnWindowChromeChanged() {
  if (window_channel_ == nullptr) return;
  window_channel_->InvokeMethod(
      "windowChromeChanged",
      std::make_unique<flutter::EncodableValue>(WindowChromePayload()));
}

void FlutterWindow::UnregisterHotkeys() {
  for (const auto& entry : hotkey_actions_) {
    ::UnregisterHotKey(GetHandle(), entry.first);
  }
  hotkey_actions_.clear();
}

void FlutterWindow::OnDestroy() {
  UnregisterHotkeys();
  // Tear the channels down before the engine/messenger they borrow from.
  hotkeys_channel_ = nullptr;
  window_channel_ = nullptr;
  theme_channel_ = nullptr;
  activity_channel_ = nullptr;
  spell_checker_ = nullptr;
  // Joins its worker, so nothing is posted to this window after it's gone.
  receipt_ocr_ = nullptr;
  // Takes its icon away.
  tray_timer_ = nullptr;
  // Joins its thread, so nothing reads this window after it's gone.
  hang_watchdog_ = nullptr;

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

// Flutter asks Dart too, so that what was typed a moment ago is saved, but only
// as the app's last window closes. It counts every one of the process that
// nothing owns, hidden or not, and there are always more: GDI+'s, which a plugin
// starts, and the tray's. So it never did.
bool FlutterWindow::WaitsToClose() {
  // Closed again while it waits: the user means it.
  if (close_agreed_ || close_asked_ || window_channel_ == nullptr) return false;
  close_asked_ = true;
  const HWND window = GetHandle();
  ::SetTimer(window, kCloseTimer, kCloseTimeoutMs, nullptr);
  // By the window alone, which a late answer may find gone.
  const auto answer = [window](bool agreed) {
    ::PostMessageW(window, CloseAnswerMessage(), agreed ? TRUE : FALSE, 0);
  };
  window_channel_->InvokeMethod(
      "closing", nullptr,
      std::make_unique<flutter::MethodResultFunctions<>>(
          [answer](const flutter::EncodableValue* result) {
            const bool* agreed =
                result != nullptr ? std::get_if<bool>(result) : nullptr;
            answer(agreed == nullptr || *agreed);
          },
          [answer](const std::string&, const std::string&,
                   const flutter::EncodableValue*) { answer(true); },
          [answer]() { answer(true); }));
  return true;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE &&
      ((tray_timer_ && tray_timer_->HideInsteadOfClosing()) ||
       WaitsToClose())) {
    return 0;
  }
  if (message == CloseAnswerMessage()) {
    if (close_asked_) {
      ::KillTimer(hwnd, kCloseTimer);
      close_asked_ = false;
      close_agreed_ = wparam != 0;
      if (close_agreed_) ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == kCloseTimer) {
    ::SendMessageW(hwnd, CloseAnswerMessage(), TRUE, 0);
    return 0;
  }

  if (message == WM_ENDSESSION && wparam && tray_timer_) {
    tray_timer_->EndSession();
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  // A registered message, so an `if`: a case label needs a constant.
  if (message == ReceiptOcr::DoneMessage()) {
    if (receipt_ocr_) receipt_ocr_->Drain();
    return 0;
  }

  if (message == WM_HOTKEY) {
    auto found = hotkey_actions_.find(static_cast<int>(wparam));
    if (found != hotkey_actions_.end() && hotkeys_channel_ != nullptr) {
      flutter::EncodableMap args;
      args[flutter::EncodableValue("action")] =
          flutter::EncodableValue(found->second);
      hotkeys_channel_->InvokeMethod(
          "pressed", std::make_unique<flutter::EncodableValue>(args));
    }
    return 0;
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
