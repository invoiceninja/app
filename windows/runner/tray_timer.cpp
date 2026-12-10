#include "tray_timer.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cstdint>
#include <utility>
#include <vector>

#include "resource.h"

namespace {

constexpr wchar_t kClassName[] = L"InvoiceNinjaTray";
constexpr UINT kIconId = 1;
constexpr UINT kIconMessage = WM_APP + 1;
constexpr UINT kShowMenuMessage = WM_APP + 2;

// GUID_SESSION_DISPLAY_STATUS, which the SDK only declares. The session's, not
// the console's: someone working over Remote Desktop has the console's off.
constexpr GUID kDisplayState = {
    0x2b84c20e,
    0xad23,
    0x4ddf,
    {0x93, 0xdb, 0x05, 0xff, 0xbd, 0x7e, 0xfc, 0xa5}};

std::wstring Wide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), length);
  return wide;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  return it == map.end() ? nullptr : &it->second;
}

bool BoolOf(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag != nullptr && *flag;
}

std::string StringOf(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text == nullptr ? std::string() : *text;
}

// A menu takes `&` for its underlined letter.
std::wstring MenuText(const std::string& title, const std::string& time) {
  std::wstring text;
  for (const wchar_t c : Wide(title)) {
    text += c == L'\t' ? L' ' : c;
    if (c == L'&') text += c;
  }
  // After a tab, as a shortcut is: Windows lines those up at the far edge.
  if (!time.empty()) text += L'\t' + Wide(time);
  return text;
}

// The taskbar's own colour, which is not the apps'.
bool TaskbarIsLight() {
  DWORD light = 0;
  DWORD size = sizeof(light);
  return ::RegGetValueW(
             HKEY_CURRENT_USER,
             L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\"
             L"Personalize",
             L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light,
             &size) == ERROR_SUCCESS &&
         light != 0;
}

// Dart's frame as an icon: straight RGBA, top row first, `size` square. An
// icon's colour is straight (not premultiplied) BGRA; its mask is ignored
// where the colour has alpha, but there must be one.
HICON IconFromRgba(int size, const std::vector<uint8_t>& rgba) {
  if (size <= 0 || size > 256 ||
      rgba.size() != static_cast<size_t>(size) * size * 4) {
    return nullptr;
  }
  BITMAPV5HEADER header = {};
  header.bV5Size = sizeof(header);
  header.bV5Width = size;
  header.bV5Height = -size;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  const HDC screen = ::GetDC(nullptr);
  const HBITMAP color =
      ::CreateDIBSection(screen, reinterpret_cast<BITMAPINFO*>(&header),
                         DIB_RGB_COLORS, &bits, nullptr, 0);
  ::ReleaseDC(nullptr, screen);
  if (color == nullptr || bits == nullptr) {
    if (color != nullptr) ::DeleteObject(color);
    return nullptr;
  }
  auto* out = static_cast<uint8_t*>(bits);
  for (size_t i = 0; i < rgba.size(); i += 4) {
    out[i] = rgba[i + 2];
    out[i + 1] = rgba[i + 1];
    out[i + 2] = rgba[i];
    out[i + 3] = rgba[i + 3];
  }
  const std::vector<uint8_t> blank(((size + 15) / 16) * 2 * size, 0);
  const HBITMAP mask = ::CreateBitmap(size, size, 1, 1, blank.data());
  HICON icon = nullptr;
  if (mask != nullptr) {
    ICONINFO info = {};
    info.fIcon = TRUE;
    info.hbmMask = mask;
    info.hbmColor = color;
    icon = ::CreateIconIndirect(&info);
    ::DeleteObject(mask);
  }
  ::DeleteObject(color);
  return icon;
}

}  // namespace

TrayTimer::TrayTimer(flutter::BinaryMessenger* messenger, HWND main_window)
    : main_window_(main_window) {
  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = instance;
  window_class.lpszClassName = kClassName;
  ::RegisterClassW(&window_class);
  // Top-level, not message-only: those miss the broadcasts handled below.
  window_ = ::CreateWindowExW(WS_EX_TOOLWINDOW, kClassName, L"", WS_POPUP, 0, 0,
                              0, 0, nullptr, nullptr, instance, this);
  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  display_ = ::RegisterPowerSettingNotification(window_, &kDisplayState,
                                                DEVICE_NOTIFY_WINDOW_HANDLE);

  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "invoice_ninja/menu_bar_timer",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const std::string& method = call.method_name();
    if (method == "tray") {
      if (const auto* state =
              std::get_if<flutter::EncodableMap>(call.arguments())) {
        Update(*state);
      }
      result->Success();
    } else if (method == "iconSpec") {
      const flutter::EncodableMap spec = IconSpec();
      spec_known_ = true;
      spec_size_ = std::get<int32_t>(spec.at(flutter::EncodableValue("size")));
      spec_dark_ = std::get<bool>(spec.at(flutter::EncodableValue("dark")));
      spec_motion_ = std::get<bool>(spec.at(flutter::EncodableValue("motion")));
      result->Success(flutter::EncodableValue(spec));
    } else if (method == "icon") {
      const auto* image = std::get_if<flutter::EncodableMap>(call.arguments());
      result->Success(
          flutter::EncodableValue(image != nullptr && SetDrawnIcon(*image)));
    } else if (method == "showWindow") {
      ShowMainWindow();
      result->Success();
    } else if (method == "quit") {
      // Through the window's own close, where Dart is asked first and saves what
      // it has to.
      quitting_ = true;
      ::PostMessageW(main_window_, WM_CLOSE, 0, 0);
      result->Success();
    } else if (method == "notify") {
      const auto* text = std::get_if<std::string>(call.arguments());
      if (text != nullptr && added_) {
        NOTIFYICONDATAW data = {};
        data.cbSize = sizeof(data);
        data.hWnd = window_;
        data.uID = kIconId;
        data.uFlags = NIF_INFO;
        data.dwInfoFlags = NIIF_NONE;
        ::lstrcpynW(data.szInfo, Wide(*text).c_str(), ARRAYSIZE(data.szInfo));
        ::lstrcpynW(data.szInfoTitle, L"Invoice Ninja",
                    ARRAYSIZE(data.szInfoTitle));
        ::Shell_NotifyIconW(NIM_MODIFY, &data);
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

TrayTimer::~TrayTimer() {
  *alive_ = false;
  if (display_ != nullptr) ::UnregisterPowerSettingNotification(display_);
  channel_->SetMethodCallHandler(nullptr);
  // Or it stays, dead, until the mouse passes over it.
  Remove();
  if (icon_ != nullptr) ::DestroyIcon(icon_);
  if (drawn_icon_ != nullptr) ::DestroyIcon(drawn_icon_);
  if (window_ != nullptr) {
    ::SetWindowLongPtrW(window_, GWLP_USERDATA, 0);
    ::DestroyWindow(window_);
  }
}

bool TrayTimer::HideInsteadOfClosing() {
  if (quitting_ || !added_ || !keeps_running_) return false;
  hidden_main_ = true;
  ::ShowWindow(main_window_, SW_HIDE);
  channel_->InvokeMethod("closed", nullptr);
  return true;
}

LRESULT CALLBACK TrayTimer::WindowProc(HWND window, UINT message,
                                       WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* self =
      reinterpret_cast<TrayTimer*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (self == nullptr || self->window_ == nullptr || !self->channel_) {
    return ::DefWindowProcW(window, message, wparam, lparam);
  }
  return self->Handle(message, wparam, lparam);
}

LRESULT TrayTimer::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == taskbar_created_ && taskbar_created_ != 0) {
    // Explorer restarted, and forgot every icon. Or only the display's scale
    // changed and it forgot none, when adding one it has would fail.
    added_ = true;
    Remove();
    if (visible_) AddOrModify();
    ShowIfStranded();
    SendIconSpecIfChanged();
    return 0;
  }
  switch (message) {
    case kIconMessage: {
      const UINT event = LOWORD(lparam);
      // Version 4: the point is in wparam, for the mouse and the keyboard both.
      const POINT at = {static_cast<short>(LOWORD(wparam)),
                        static_cast<short>(HIWORD(wparam))};
      if (event == NIN_SELECT || event == NIN_KEYSELECT ||
          event == WM_CONTEXTMENU) {
        AskForMenu(at);
      }
      return 0;
    }
    case kShowMenuMessage:
      ShowMenu();
      return 0;
    // An installer closes every window it can find.
    case WM_CLOSE:
      return 0;
    case WM_POWERBROADCAST:
      if (wparam == PBT_POWERSETTINGCHANGE) {
        const auto* setting =
            reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam);
        if (::IsEqualGUID(setting->PowerSetting, kDisplayState)) {
          // 0 is off; dimmed counts as on.
          channel_->InvokeMethod(
              "display",
              std::make_unique<flutter::EncodableValue>(setting->Data[0] != 0));
        }
      }
      return TRUE;
    // The taskbar's colour, or its scale.
    case WM_SETTINGCHANGE:
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      if (visible_) AddOrModify();
      // Dart draws the next frame for it.
      SendIconSpecIfChanged();
      return 0;
    default:
      return ::DefWindowProcW(window_, message, wparam, lparam);
  }
}

void TrayTimer::Update(const flutter::EncodableMap& state) {
  visible_ = BoolOf(state, "visible");
  keeps_running_ = BoolOf(state, "keepsRunning");
  rtl_ = BoolOf(state, "rtl");
  mood_ = StringOf(state, "mood");
  tip_ = Wide(StringOf(state, "tip"));
  if (visible_) {
    AddOrModify();
  } else {
    Remove();
  }
  ShowIfStranded();
}

void TrayTimer::ShowIfStranded() {
  if (!added_ && hidden_main_ && !::IsWindowVisible(main_window_)) {
    ShowMainWindow();
  }
}

void TrayTimer::AddOrModify() {
  const HICON old = icon_;
  icon_ = drawn_icon_ != nullptr ? nullptr : LoadMood();
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kIconId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kIconMessage;
  data.hIcon = drawn_icon_ != nullptr ? drawn_icon_ : icon_;
  ::lstrcpynW(data.szTip, tip_.c_str(), ARRAYSIZE(data.szTip));
  added_ = added_ && ::Shell_NotifyIconW(NIM_MODIFY, &data);
  if (!added_ && ::Shell_NotifyIconW(NIM_ADD, &data)) {
    added_ = true;
    data.uVersion = NOTIFYICON_VERSION_4;
    ::Shell_NotifyIconW(NIM_SETVERSION, &data);
  }
  if (old != nullptr) ::DestroyIcon(old);
}

bool TrayTimer::SetDrawnIcon(const flutter::EncodableMap& image) {
  const auto* size_value = Find(image, "size");
  const auto* size = size_value ? std::get_if<int32_t>(size_value) : nullptr;
  const auto* rgba_value = Find(image, "rgba");
  const auto* rgba =
      rgba_value ? std::get_if<std::vector<uint8_t>>(rgba_value) : nullptr;
  if (size == nullptr || rgba == nullptr) return false;
  const HICON icon = IconFromRgba(*size, *rgba);
  if (icon == nullptr) return false;
  bool shown = true;
  if (added_) {
    NOTIFYICONDATAW data = {};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kIconId;
    data.uFlags = NIF_ICON;
    data.hIcon = icon;
    shown = ::Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
  }
  // The taskbar keeps a copy of its own: the old one can go.
  const HICON old = drawn_icon_;
  drawn_icon_ = icon;
  if (old != nullptr) ::DestroyIcon(old);
  if (shown && icon_ != nullptr) {
    ::DestroyIcon(icon_);
    icon_ = nullptr;
  }
  return shown;
}

flutter::EncodableMap TrayTimer::IconSpec() const {
  const HWND taskbar = ::FindWindowW(L"Shell_TrayWnd", nullptr);
  const UINT dpi =
      taskbar != nullptr ? ::GetDpiForWindow(taskbar) : ::GetDpiForSystem();
  const int size = ::GetSystemMetricsForDpi(SM_CXSMICON, dpi == 0 ? 96 : dpi);
  // Off with "Animation effects" off, or "Animate controls and elements".
  BOOL animate = TRUE;
  ::SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0);
  return flutter::EncodableMap{
      {flutter::EncodableValue("size"),
       flutter::EncodableValue(static_cast<int32_t>(size))},
      {flutter::EncodableValue("dark"),
       flutter::EncodableValue(!TaskbarIsLight())},
      {flutter::EncodableValue("motion"),
       flutter::EncodableValue(animate != FALSE)},
  };
}

void TrayTimer::SendIconSpecIfChanged() {
  // Not before Dart has asked: it asks as the icon first shows.
  if (!spec_known_) return;
  const flutter::EncodableMap spec = IconSpec();
  const int size = std::get<int32_t>(spec.at(flutter::EncodableValue("size")));
  const bool dark = std::get<bool>(spec.at(flutter::EncodableValue("dark")));
  const bool motion = std::get<bool>(spec.at(flutter::EncodableValue("motion")));
  if (size == spec_size_ && dark == spec_dark_ && motion == spec_motion_) {
    return;
  }
  spec_size_ = size;
  spec_dark_ = dark;
  spec_motion_ = motion;
  channel_->InvokeMethod("iconSpec",
                         std::make_unique<flutter::EncodableValue>(spec));
}

void TrayTimer::Remove() {

  if (!added_) return;
  added_ = false;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &data);
}

HICON TrayTimer::LoadMood() {
  const bool light = TaskbarIsLight();
  int id = light ? IDI_TRAY_ASLEEP_LIGHT : IDI_TRAY_ASLEEP_DARK;
  if (mood_ == "awake") id = light ? IDI_TRAY_AWAKE_LIGHT : IDI_TRAY_AWAKE_DARK;
  if (mood_ == "wary") id = light ? IDI_TRAY_WARY_LIGHT : IDI_TRAY_WARY_DARK;
  const HWND taskbar = ::FindWindowW(L"Shell_TrayWnd", nullptr);
  const UINT dpi =
      taskbar != nullptr ? ::GetDpiForWindow(taskbar) : ::GetDpiForSystem();
  const int size = ::GetSystemMetricsForDpi(SM_CXSMICON, dpi == 0 ? 96 : dpi);
  return static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr),
                                         MAKEINTRESOURCEW(id), IMAGE_ICON, size,
                                         size, LR_DEFAULTCOLOR));
}

void TrayTimer::AskForMenu(POINT at) {
  if (menu_open_) return;
  channel_->InvokeMethod(
      "menu", nullptr,
      std::make_unique<flutter::MethodResultFunctions<>>(
          [this, at,
           alive = alive_](const flutter::EncodableValue* result) {
            if (!*alive || menu_open_) return;
            const auto* rows =
                result ? std::get_if<flutter::EncodableList>(result) : nullptr;
            if (rows == nullptr || rows->empty()) return;
            rows_ = *rows;
            menu_at_ = at;
            // Not from here: a menu runs until it is closed, and Dart, on this
            // same thread, would be stopped for as long.
            ::PostMessageW(window_, kShowMenuMessage, 0, 0);
          },
          nullptr, nullptr));
}

void TrayTimer::ShowMenu() {
  if (menu_open_ || !added_) return;
  std::vector<std::string> keys;
  const HMENU menu = BuildMenu(rows_, &keys);
  const std::shared_ptr<bool> alive = alive_;
  menu_open_ = true;
  // Or a click elsewhere doesn't close it.
  ::SetForegroundWindow(window_);
  UINT flags = TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN;
  flags |= ::GetSystemMetrics(SM_MENUDROPALIGNMENT) != 0 ? TPM_RIGHTALIGN
                                                         : TPM_LEFTALIGN;
  if (rtl_) flags |= TPM_LAYOUTRTL;
  const UINT chosen = static_cast<UINT>(
      ::TrackPopupMenuEx(menu, flags, menu_at_.x, menu_at_.y, window_, nullptr));
  ::DestroyMenu(menu);
  if (!*alive) return;
  ::PostMessageW(window_, WM_NULL, 0, 0);
  menu_open_ = false;
  const std::string key =
      chosen > 0 && chosen <= keys.size() ? keys[chosen - 1] : std::string();
  channel_->InvokeMethod("chosen",
                         std::make_unique<flutter::EncodableValue>(key));
}

HMENU TrayTimer::BuildMenu(const flutter::EncodableList& rows,
                           std::vector<std::string>* keys) {
  const HMENU menu = ::CreatePopupMenu();
  for (const auto& value : rows) {
    const auto* row = std::get_if<flutter::EncodableMap>(&value);
    if (row == nullptr) continue;
    if (BoolOf(*row, "separator")) {
      ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      continue;
    }
    const std::wstring text =
        MenuText(StringOf(*row, "title"), StringOf(*row, "time"));
    UINT flags = MF_STRING;
    const auto* children = Find(*row, "rows");
    const auto* submenu =
        children ? std::get_if<flutter::EncodableList>(children) : nullptr;
    if (submenu != nullptr) {
      ::AppendMenuW(menu, flags | MF_POPUP,
                    reinterpret_cast<UINT_PTR>(BuildMenu(*submenu, keys)),
                    text.c_str());
      continue;
    }
    const std::string key = StringOf(*row, "key");
    if (key.empty()) flags |= MF_DISABLED | MF_GRAYED;
    if (BoolOf(*row, "checked")) flags |= MF_CHECKED;
    keys->push_back(key);
    ::AppendMenuW(menu, flags, static_cast<UINT_PTR>(keys->size()),
                  text.c_str());
  }
  return menu;
}

void TrayTimer::ShowMainWindow() {
  hidden_main_ = false;
  ::ShowWindow(main_window_, ::IsIconic(main_window_) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(main_window_);
}
