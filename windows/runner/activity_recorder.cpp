#include "activity_recorder.h"

#include <appmodel.h>
#include <dpapi.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <shobjidl.h>
#include <wtsapi32.h>

#include <chrono>
#include <cstring>
#include <mutex>
#include <optional>
#include <thread>
#include <utility>

#include "activity_programs.h"

namespace {

using activity::AwayReason;
using activity::Spans;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr wchar_t kClassName[] = L"InvoiceNinjaActivityRecorder";
constexpr UINT_PTR kTickTimer = 1;
constexpr UINT_PTR kRetryTimer = 2;
// How often idle and the front window's title are read.
constexpr UINT kTickMs = 15 * 1000;
constexpr UINT kRetryMs = 1000;
constexpr int kRetries = 3;
// Posted when a lookup is done.
constexpr UINT kLookedUp = WM_APP + 1;

// GUID_SESSION_DISPLAY_STATUS: 0 off, 1 on, 2 dimmed, for this session's
// display. Spelled out, or it needs initguid.h in one file of the program.
constexpr GUID kSessionDisplay = {
    0x2b84c20e,
    0xad23,
    0x4ddf,
    {0x93, 0xdb, 0x05, 0xff, 0xbd, 0x7e, 0xfc, 0xa5}};

// The one recorder, for the hook's callback, which carries no pointer.
ActivityRecorder* g_recorder = nullptr;

int64_t Now() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return std::string();
  const int units = static_cast<int>(text.size());
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, text.data(), units,
                                         nullptr, 0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.data(), units, out.data(), size,
                        nullptr, nullptr);
  return out;
}

// Milliseconds since the last input in this session: when it was, never what
// it was. None if Windows won't say.
std::optional<DWORD> SinceInput() {
  LASTINPUTINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetLastInputInfo(&info)) return std::nullopt;
  return SinceTick(::GetTickCount(), info.dwTime);
}

// The full path of the program a process runs, or empty when Windows won't
// say.
std::wstring PathOf(DWORD pid) {
  if (pid == 0) return std::wstring();
  const HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) return std::wstring();
  std::wstring path(32768, L'\0');
  DWORD size = static_cast<DWORD>(path.size());
  const BOOL ok = ::QueryFullProcessImageNameW(process, 0, path.data(), &size);
  ::CloseHandle(process);
  path.resize(ok ? size : 0);
  return path;
}

// A Store app's application ID, or empty for a desktop program.
std::string AppIdOf(DWORD pid) {
  const HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) return std::string();
  wchar_t id[130] = {};  // APPLICATION_USER_MODEL_ID_MAX_LENGTH.
  UINT32 length = ARRAYSIZE(id);
  const LONG result = ::GetApplicationUserModelId(process, &length, id);
  ::CloseHandle(process);
  if (result != ERROR_SUCCESS) return std::string();
  return Utf8(id);
}

// Whether a program runs from another computer, whose disk may take a minute
// to say it is gone.
bool IsRemote(const std::wstring& path) {
  if (path.compare(0, 2, L"\\\\") == 0) return true;
  return path.size() > 2 &&
         ::GetDriveTypeW(path.substr(0, 3).c_str()) == DRIVE_REMOTE;
}

// The name a program gives itself, else its file's.
std::string ReadName(const std::wstring& path) {
  const std::string file = ProgramName(Utf8(path));
  if (IsRemote(path)) return file;
  DWORD ignored = 0;
  const DWORD size = ::GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (size == 0) return file;
  std::vector<BYTE> data(size);
  struct Translation {
    WORD language;
    WORD code_page;
  };
  Translation* translation = nullptr;
  UINT length = 0;
  if (!::GetFileVersionInfoW(path.c_str(), 0, size, data.data()) ||
      !::VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                        reinterpret_cast<void**>(&translation), &length) ||
      length < sizeof(Translation)) {
    return file;
  }
  wchar_t key[64];
  ::wsprintfW(key, L"\\StringFileInfo\\%04x%04x\\FileDescription",
              translation->language, translation->code_page);
  wchar_t* text = nullptr;
  if (!::VerQueryValueW(data.data(), key, reinterpret_cast<void**>(&text),
                        &length) ||
      text == nullptr) {
    return file;
  }
  // |length| counts the terminator, and some files have several.
  size_t end = 0;
  while (end < length && text[end] != L'\0') ++end;
  const std::string name =
      activity::KeptTitle(Utf8(std::wstring(text, end)));
  return name.empty() ? file : name;
}

// What Windows offers for opening web links. Not on the main thread: it reads
// the registry and may ask other programs' code.
std::set<std::string> ReadWebPrograms() {
  std::set<std::string> found;
  const HRESULT com = ::CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  if (FAILED(com)) return found;
  IEnumAssocHandlers* handlers = nullptr;
  if (SUCCEEDED(::SHAssocEnumHandlersForProtocolByApplication(
          L"https", __uuidof(IEnumAssocHandlers),
          reinterpret_cast<void**>(&handlers))) &&
      handlers != nullptr) {
    IAssocHandler* handler = nullptr;
    while (handlers->Next(1, &handler, nullptr) == S_OK) {
      LPWSTR name = nullptr;
      if (SUCCEEDED(handler->GetName(&name)) && name != nullptr) {
        found.insert(Utf8(name));
        ::CoTaskMemFree(name);
      }
      handler->Release();
      handler = nullptr;
    }
    handlers->Release();
  }
  ::CoUninitialize();
  return found;
}

struct CoreWindow {
  DWORD frame_pid;
  DWORD pid;
};

// A Store app draws in a window of its own inside a frame that belongs to
// Windows (ApplicationFrameHost): the child of another process is the app.
BOOL CALLBACK FindCoreWindow(HWND child, LPARAM lparam) {
  auto* found = reinterpret_cast<CoreWindow*>(lparam);
  wchar_t name[64] = {};
  if (::GetClassNameW(child, name, ARRAYSIZE(name)) == 0 ||
      ::lstrcmpW(name, L"Windows.UI.Core.CoreWindow") != 0) {
    return TRUE;
  }
  DWORD pid = 0;
  ::GetWindowThreadProcessId(child, &pid);
  if (pid == 0 || pid == found->frame_pid) return TRUE;
  found->pid = pid;
  return FALSE;
}

// The program a window belongs to. Empty when it can't be told, or not yet: a
// Store app's own window comes a moment after its frame.
std::wstring ProgramOf(HWND window, DWORD* pid) {
  *pid = 0;
  ::GetWindowThreadProcessId(window, pid);
  const std::wstring path = PathOf(*pid);
  if (ProgramId(Utf8(path)) != kStoreAppFrame) return path;
  CoreWindow found = {*pid, 0};
  ::EnumChildWindows(window, FindCoreWindow, reinterpret_cast<LPARAM>(&found));
  *pid = found.pid;
  return PathOf(found.pid);
}

std::wstring TextOf(HWND window) {
  // Another program's title comes from Windows, not from the program, so one
  // that hangs can't hold this up.
  wchar_t text[1024] = {};
  const int length = ::GetWindowTextW(window, text, ARRAYSIZE(text));
  return std::wstring(text, length > 0 ? static_cast<size_t>(length) : 0);
}

// The title of the document in front: for a dialog, of the window it belongs
// to, so "Save As" is not a document of its own. Only of the same program: a
// window can belong to another's, and that one may be a browser.
std::wstring TitleOf(HWND window) {
  const HWND owner = ::GetAncestor(window, GA_ROOTOWNER);
  DWORD pid = 0;
  DWORD owner_pid = 0;
  ::GetWindowThreadProcessId(window, &pid);
  if (owner != nullptr) ::GetWindowThreadProcessId(owner, &owner_pid);
  if (owner != window && pid != 0 && owner_pid == pid &&
      ::IsWindowVisible(owner)) {
    const std::wstring title = TextOf(owner);
    if (!title.empty()) return title;
  }
  return TextOf(window);
}

// %LOCALAPPDATA%\InvoiceNinja\activity.dat; inside the Store package Windows
// keeps it in the package's own folder and removes it on uninstall.
std::wstring PendingPath(bool create) {
  wchar_t base[MAX_PATH];
  const DWORD length =
      ::GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return std::wstring();
  const std::wstring dir = std::wstring(base) + L"\\InvoiceNinja";
  if (create) ::CreateDirectoryW(dir.c_str(), nullptr);
  return dir + L"\\activity.dat";
}

void DiscardPending() {
  const std::wstring path = PendingPath(false);
  if (!path.empty()) ::DeleteFileW(path.c_str());
}

// Encrypted for this Windows user (DPAPI): the span names a program and a
// window, and the user was told what is recorded is stored encrypted. What
// can't be encrypted or written whole is not kept.
void WritePending(const std::string& bytes) {
  const std::wstring path = PendingPath(true);
  if (bytes.empty() || path.empty()) return;
  DATA_BLOB in = {};
  in.cbData = static_cast<DWORD>(bytes.size());
  in.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(bytes.data()));
  DATA_BLOB out = {};
  if (!::CryptProtectData(&in, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    return;
  }
  const HANDLE file = ::CreateFileW(
      path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
      FILE_ATTRIBUTE_NORMAL | FILE_FLAG_WRITE_THROUGH, nullptr);
  bool written = false;
  if (file != INVALID_HANDLE_VALUE) {
    DWORD count = 0;
    written = ::WriteFile(file, out.pbData, out.cbData, &count, nullptr) &&
              count == out.cbData;
    ::CloseHandle(file);
  }
  ::LocalFree(out.pbData);
  if (!written) ::DeleteFileW(path.c_str());
}

std::string ReadPending() {
  const std::wstring path = PendingPath(false);
  if (path.empty()) return std::string();
  const HANDLE file =
      ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return std::string();
  std::string bytes;
  LARGE_INTEGER size = {};
  // A quit keeps two spans at most, so anything large is not our file.
  if (::GetFileSizeEx(file, &size) && size.QuadPart > 0 &&
      size.QuadPart <= 1024 * 1024) {
    bytes.resize(static_cast<size_t>(size.QuadPart));
    DWORD count = 0;
    if (!::ReadFile(file, bytes.data(), static_cast<DWORD>(bytes.size()),
                    &count, nullptr) ||
        count != bytes.size()) {
      bytes.clear();
    }
  }
  ::CloseHandle(file);
  if (bytes.empty()) return bytes;
  DATA_BLOB in = {};
  in.cbData = static_cast<DWORD>(bytes.size());
  in.pbData = reinterpret_cast<BYTE*>(bytes.data());
  DATA_BLOB out = {};
  if (!::CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr,
                            CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    return std::string();
  }
  std::string plain(reinterpret_cast<const char*>(out.pbData), out.cbData);
  ::LocalFree(out.pbData);
  return plain;
}

EncodableList ListOf(const Spans& spans) {
  EncodableList list;
  for (const activity::Span& span : spans) {
    EncodableList gaps;
    for (const activity::Gap& gap : span.gaps) {
      gaps.push_back(EncodableValue(EncodableMap{
          {EncodableValue("s"), EncodableValue(gap.start)},
          {EncodableValue("e"), EncodableValue(gap.end)},
          {EncodableValue("k"), EncodableValue(gap.away ? "away" : "idle")},
      }));
    }
    EncodableMap map{
        {EncodableValue("appId"), EncodableValue(span.app_id)},
        {EncodableValue("appName"), EncodableValue(span.app_name)},
        {EncodableValue("start"), EncodableValue(span.start)},
        {EncodableValue("end"), EncodableValue(span.end)},
        {EncodableValue("gaps"), EncodableValue(gaps)},
    };
    if (!span.title.empty()) {
      map[EncodableValue("title")] = EncodableValue(span.title);
    }
    list.push_back(EncodableValue(map));
  }
  return list;
}

const EncodableValue* Find(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

std::string TextIn(const EncodableMap& map, const char* key) {
  const EncodableValue* value = Find(map, key);
  const auto* text =
      value != nullptr ? std::get_if<std::string>(value) : nullptr;
  return text != nullptr ? *text : std::string();
}

std::vector<std::string> TextsIn(const EncodableMap& map, const char* key) {
  std::vector<std::string> out;
  const EncodableValue* value = Find(map, key);
  const auto* list =
      value != nullptr ? std::get_if<EncodableList>(value) : nullptr;
  if (list == nullptr) return out;
  for (const EncodableValue& item : *list) {
    if (const auto* text = std::get_if<std::string>(&item)) {
      out.push_back(*text);
    }
  }
  return out;
}

}  // namespace

// What the threads that look a program up share with the recorder. They hold
// it, never the recorder, so one that is slow outlives a stop safely.
struct ActivityRecorder::Lookups {
  struct Answer {
    std::wstring path;
    std::string name;
    // Whether it asked for the browsers, and what Windows said.
    bool asked_web = false;
    std::set<std::string> web;
  };
  std::mutex lock;
  // Told when an answer is in; none while not recording.
  HWND window = nullptr;
  std::vector<Answer> answers;
};

ActivityRecorder::ActivityRecorder(flutter::BinaryMessenger* messenger) {
  g_recorder = this;
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "invoice_ninja/activity",
      &flutter::StandardMethodCodec::GetInstance());
  lookups_ = std::make_shared<Lookups>();
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const std::string& method = call.method_name();
    if (method == "idleSeconds") {
      const std::optional<DWORD> idle = SinceInput();
      if (idle) {
        result->Success(EncodableValue(*idle / 1000.0));
      } else {
        result->Success();
      }
    } else if (method == "recorderStart") {
      AnswerStart(std::get_if<EncodableMap>(call.arguments()), *result);
      activity::ScrubStack();
    } else if (method == "recorderStop") {
      AnswerStop(*result);
      activity::ScrubStack();
    } else if (method == "recorderDiscard") {
      DiscardPending();
      result->Success();
    } else if (method == "recorderStatus") {
      // Windows gives any program a window's title.
      result->Success(EncodableValue(
          EncodableMap{{EncodableValue("titles"), EncodableValue(true)}}));
    } else if (method == "runningApps") {
      result->Success(EncodableValue(RunningApps()));
    } else {
      result->NotImplemented();
    }
  });
}

ActivityRecorder::~ActivityRecorder() {
  StopForQuit();
  channel_->SetMethodCallHandler(nullptr);
  g_recorder = nullptr;
}

void ActivityRecorder::AnswerStart(
    const EncodableMap* args, flutter::MethodResult<EncodableValue>& result) {
  const EncodableMap none;
  const EncodableMap& given = args != nullptr ? *args : none;
  // What the last quit kept, once, and only for the user it was of.
  const Spans kept =
      activity::pending::Decode(ReadPending(), TextIn(given, "owner"));
  DiscardPending();
  if (Start(given)) {
    result.Success(EncodableValue(ListOf(kept)));
  } else {
    result.Error("recorder", "Windows made no window for it");
  }
}

// Whatever stops recording here (a pause, a sign-out, a wipe) is handed the
// open span, so nothing a quit kept may stay behind.
void ActivityRecorder::AnswerStop(
    flutter::MethodResult<EncodableValue>& result) {
  DiscardPending();
  result.Success(EncodableValue(ListOf(Stop())));
}

bool ActivityRecorder::Start(const EncodableMap& args) {
  const EncodableValue* titles = Find(args, "titles");
  const bool* wanted = titles != nullptr ? std::get_if<bool>(titles) : nullptr;
  const bool had_titles = titles_;
  browsers_ = TextsIn(args, "browsers");
  // Without the list of browsers no title is safe to read.
  titles_ = wanted != nullptr && *wanted && !browsers_.empty();
  if (titles_ && !had_titles) {
    // Those looked up without titles were not asked about browsers.
    asked_.clear();
  }
  excluded_ = TextsIn(args, "excluded");
  owner_ = TextIn(args, "owner");
  if (running_) return true;

  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = instance;
  window_class.lpszClassName = kClassName;
  ::RegisterClassW(&window_class);
  // Top-level, not message-only: those miss the power broadcasts.
  window_ = ::CreateWindowExW(WS_EX_TOOLWINDOW, kClassName, L"", WS_POPUP, 0, 0,
                              0, 0, nullptr, nullptr, instance, nullptr);
  if (window_ == nullptr) return false;
  running_ = true;
  builder_ = activity::SpanBuilder();
  // GetLastInputInfo tells only of this session's input.
  builder_.input_is_own_session = true;
  {
    const std::lock_guard<std::mutex> hold(lookups_->lock);
    lookups_->window = window_;
  }
  ::SetTimer(window_, kTickTimer, kTickMs, nullptr);
  ::WTSRegisterSessionNotification(window_, NOTIFY_FOR_THIS_SESSION);
  display_ = ::RegisterPowerSettingNotification(window_, &kSessionDisplay,
                                                DEVICE_NOTIFY_WINDOW_HANDLE);
  // A PC with Modern Standby tells of a sleep only a program that asked.
  suspend_ = ::RegisterSuspendResumeNotification(window_,
                                                 DEVICE_NOTIFY_WINDOW_HANDLE);
  // Out of context: no code of ours runs in another program.
  hook_ = ::SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                            nullptr, ForegroundChanged, 0, 0,
                            WINEVENT_OUTOFCONTEXT);
  ReadFront();
  return true;
}

Spans ActivityRecorder::Stop() {
  if (!running_) return {};
  running_ = false;
  if (hook_ != nullptr) ::UnhookWinEvent(hook_);
  hook_ = nullptr;
  if (display_ != nullptr) ::UnregisterPowerSettingNotification(display_);
  display_ = nullptr;
  if (suspend_ != nullptr) ::UnregisterSuspendResumeNotification(suspend_);
  suspend_ = nullptr;
  {
    const std::lock_guard<std::mutex> hold(lookups_->lock);
    lookups_->window = nullptr;
    lookups_->answers.clear();
  }
  asked_.clear();
  ::WTSUnRegisterSessionNotification(window_);
  ::DestroyWindow(window_);
  window_ = nullptr;
  const int64_t now = Now();
  Spans spans = builder_.CatchUp(now);
  for (activity::Span& span : builder_.Finish(now)) {
    spans.push_back(std::move(span));
  }
  return spans;
}

void ActivityRecorder::StopForQuit() {
  // Not recording, a quit does nothing, the file included: this runs for
  // every user of the Windows app.
  if (!running_) return;
  KeepOpenSpan();
  activity::ScrubStack();
}

void ActivityRecorder::KeepOpenSpan() {
  const Spans open = Stop();
  WritePending(activity::pending::Encode(open, owner_));
}

void CALLBACK ActivityRecorder::ForegroundChanged(HWINEVENTHOOK, DWORD, HWND,
                                                  LONG, LONG, DWORD, DWORD) {
  if (g_recorder == nullptr) return;
  g_recorder->retries_ = 0;
  g_recorder->ReadFront();
  activity::ScrubStack();
}

LRESULT CALLBACK ActivityRecorder::WindowProc(HWND window, UINT message,
                                              WPARAM wparam, LPARAM lparam) {
  if (g_recorder == nullptr || !g_recorder->running_) {
    return ::DefWindowProcW(window, message, wparam, lparam);
  }
  const LRESULT result = g_recorder->Handle(window, message, wparam, lparam);
  activity::ScrubStack();
  return result;
}

LRESULT ActivityRecorder::Handle(HWND window, UINT message, WPARAM wparam,
                                 LPARAM lparam) {
  switch (message) {
    case WM_TIMER:
      if (wparam == kTickTimer) {
        Tick();
      } else if (wparam == kRetryTimer) {
        ::KillTimer(window, kRetryTimer);
        ReadFront();
      }
      return 0;
    case kLookedUp:
      TakeAnswers();
      return 0;
    // An installer closes every window it can find.
    case WM_CLOSE:
      return 0;
    case WM_WTSSESSION_CHANGE:
      switch (wparam) {
        case WTS_SESSION_LOCK:
          Away(AwayReason::kLocked);
          break;
        case WTS_SESSION_UNLOCK:
          Back(AwayReason::kLocked);
          break;
        case WTS_CONSOLE_DISCONNECT:
        case WTS_REMOTE_DISCONNECT:
          Away(AwayReason::kSession);
          break;
        case WTS_CONSOLE_CONNECT:
        case WTS_REMOTE_CONNECT:
          Back(AwayReason::kSession);
          break;
      }
      return 0;
    case WM_POWERBROADCAST:
      if (wparam == PBT_APMSUSPEND) {
        Away(AwayReason::kSleep);
      } else if (wparam == PBT_APMRESUMEAUTOMATIC ||
                 wparam == PBT_APMRESUMESUSPEND) {
        Back(AwayReason::kSleep);
      } else if (wparam == PBT_POWERSETTINGCHANGE && lparam != 0) {
        const auto* setting =
            reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam);
        if (::IsEqualGUID(setting->PowerSetting, kSessionDisplay)) {
          // Dimmed counts as on.
          if (setting->Data[0] == 0) {
            Away(AwayReason::kDisplay);
          } else {
            Back(AwayReason::kDisplay);
          }
        }
      }
      return TRUE;
    default:
      return ::DefWindowProcW(window, message, wparam, lparam);
  }
}

void ActivityRecorder::Away(AwayReason reason) {
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  Deliver(builder_.Away(reason, now));
}

void ActivityRecorder::Back(AwayReason reason) {
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  const bool was_away = builder_.is_away();
  builder_.Back(reason, now);
  if (was_away && !builder_.is_away()) ReadFront();
}

void ActivityRecorder::Tick() {
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  if (const std::optional<DWORD> idle = SinceInput()) {
    const int64_t since = static_cast<int64_t>(*idle);
    Deliver(builder_.Tick(since, now));
    if (builder_.is_away()) {
      DWORD pid = 0;
      const HWND front = ::GetForegroundWindow();
      const std::string id =
          front != nullptr ? ProgramId(Utf8(ProgramOf(front, &pid))) : "";
      builder_.SeenWhileAway(since, !id.empty() && !IsAwayProgram(id), now);
    }
  }
  for (const std::wstring& path : unanswered_) asked_.erase(path);
  unanswered_.clear();
  // A title changes with no event (another document in the same program): read
  // again, unless the user is not there to change it.
  if (!builder_.is_idle() && !builder_.is_away()) {
    retries_ = 0;
    ReadFront();
  }
}

void ActivityRecorder::ReadFront() {
  if (!running_) return;
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  if (builder_.is_away()) return;
  const HWND front = ::GetForegroundWindow();
  DWORD pid = 0;
  const std::wstring path =
      front != nullptr ? ProgramOf(front, &pid) : std::wstring();
  const std::string id = ProgramId(Utf8(path));
  if (id.empty()) {
    if (pid == 0 && retries_ < kRetries) {
      // Between two windows nothing is in front, and a Store app's frame comes
      // before its app.
      ++retries_;
      ::SetTimer(window_, kRetryTimer, kRetryMs, nullptr);
    } else if (front != nullptr) {
      // A program Windows won't name (one run by another user), or a Store app
      // that never showed, ends the span before it, as an excluded one does,
      // and is never stored.
      Deliver(builder_.Front(activity::kExcludedAppId, "", "", now));
    }
    return;
  }
  if (IsAwayProgram(id)) {
    Deliver(builder_.LockScreenInFront(now));
    return;
  }
  // Nothing more is asked about an excluded program, its name included.
  if (activity::Covered(id, excluded_)) {
    Deliver(builder_.Front(activity::kExcludedAppId, "", "", now));
    return;
  }
  const auto known = names_.find(path);
  const bool checked = web_checked_.count(path) != 0;
  if (known == names_.end() || (titles_ && !checked)) LookUp(path);
  // Until it is looked up it goes by its file's name, and until Windows has
  // said which programs are browsers, since it came forward, with no title.
  const activity::Shown shown = activity::ShownApp(
      id, known != names_.end() ? known->second : ProgramName(Utf8(path)),
      excluded_, browsers_,
      !titles_ || !checked || web_.Has(id, AppIdOf(pid)));
  std::string title;
  if (titles_ && shown.read_title) {
    title = Utf8(TitleOf(front));
    if (IsShellTitle(id, title)) title.clear();
  }
  Deliver(builder_.Front(shown.id, shown.name, title, now));
}

// Its name and the browsers, off the main thread: a disk that is slow or gone
// must not hold the app up. The browsers are asked for again with each program
// not seen before, so one installed today needs no restart.
void ActivityRecorder::LookUp(const std::wstring& path) {
  if (!asked_.insert(path).second) return;
  std::thread([lookups = lookups_, path, titles = titles_]() {
    Lookups::Answer answer;
    answer.path = path;
    answer.name = ReadName(path);
    answer.asked_web = titles;
    if (titles) answer.web = ReadWebPrograms();
    const std::lock_guard<std::mutex> hold(lookups->lock);
    // Under the lock, so the window is still ours.
    if (lookups->window == nullptr) return;
    lookups->answers.push_back(std::move(answer));
    ::PostMessageW(lookups->window, kLookedUp, 0, 0);
  }).detach();
}

void ActivityRecorder::TakeAnswers() {
  std::vector<Lookups::Answer> answers;
  {
    const std::lock_guard<std::mutex> hold(lookups_->lock);
    answers.swap(lookups_->answers);
  }
  for (Lookups::Answer& answer : answers) {
    names_[answer.path] = std::move(answer.name);
    if (!answer.asked_web) continue;
    if (answer.web.empty()) {
      // Windows didn't say: asked again at the next tick.
      unanswered_.insert(std::move(answer.path));
      continue;
    }
    web_ = WebPrograms(answer.web);
    web_checked_.insert(std::move(answer.path));
  }
  if (!answers.empty()) ReadFront();
}

void ActivityRecorder::Deliver(const Spans& spans) {
  if (spans.empty()) return;
  channel_->InvokeMethod(
      "recorderSpans",
      std::make_unique<EncodableValue>(EncodableMap{
          {EncodableValue("spans"), EncodableValue(ListOf(spans))},
          {EncodableValue("titles"), EncodableValue(true)},
      }));
}

namespace {

BOOL CALLBACK CollectWindow(HWND window, LPARAM lparam) {
  if (!::IsWindowVisible(window) ||
      ::GetWindow(window, GW_OWNER) != nullptr ||
      ::GetWindowTextLengthW(window) == 0 ||
      (::GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) != 0) {
    return TRUE;
  }
  // A Store app Windows has put to sleep still has a "visible" window.
  DWORD cloaked = 0;
  if (SUCCEEDED(::DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked,
                                        sizeof(cloaked))) &&
      cloaked != 0) {
    return TRUE;
  }
  reinterpret_cast<std::vector<HWND>*>(lparam)->push_back(window);
  return TRUE;
}

}  // namespace

// The programs open now, for Never recorded's Add app: one can be excluded
// before anything of it is recorded. Never this one.
EncodableList ActivityRecorder::RunningApps() {
  std::vector<HWND> windows;
  ::EnumWindows(CollectWindow, reinterpret_cast<LPARAM>(&windows));
  EncodableList list;
  std::set<std::string> taken;
  for (const HWND window : windows) {
    DWORD pid = 0;
    const std::wstring path = ProgramOf(window, &pid);
    const std::string id = ProgramId(Utf8(path));
    if (id.empty() || pid == ::GetCurrentProcessId() || IsAwayProgram(id) ||
        !taken.insert(id).second) {
      continue;
    }
    list.push_back(EncodableValue(EncodableMap{
        {EncodableValue("id"), EncodableValue(id)},
        {EncodableValue("name"), EncodableValue(ReadName(path))},
    }));
  }
  return list;
}
