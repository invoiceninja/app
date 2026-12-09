#include "hang_watchdog.h"

#include <dxgi.h>
#include <flutter/standard_method_codec.h>
#include <psapi.h>
#include <shellapi.h>
#include <wrl/client.h>

// Older SDKs' dbghelp.h trips C4091 ("typedef ignored"); /WX would fail on it.
#pragma warning(push)
#pragma warning(disable : 4091)
#include <dbghelp.h>
#pragma warning(pop)

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cwchar>
#include <set>
#include <vector>

#include "utils.h"

namespace {

// How long the heartbeat may be missing (or every heartbeat may report a
// frame stuck short of the screen) before it is a hang. Counted only while
// the window is on screen and the machine is awake.
constexpr ULONGLONG kHangThresholdMs = 12000;
constexpr DWORD kTickMs = 500;
// A stuck frame counts only while heartbeats arrive at least this often.
constexpr ULONGLONG kRasterNeedsPingsMs = 2500;
// A tick longer than this (the watchdog itself starved, or suspended while a
// dump was taken) counts as this much — never one jump past the threshold.
constexpr ULONGLONG kMaxTickDeltaMs = 2000;
// How often an open episode's sidecar is rewritten with its duration so far,
// so a hang the user ends by killing the app still says how long it lasted.
constexpr ULONGLONG kRewriteEveryMs = 15000;
// The longest the watchdog waits for the dump writer. It is never killed: a
// writer stopped mid-dump could leave this process's threads suspended.
constexpr DWORD kDumpTimeoutMs = 30000;
// Reports kept on disk (sent ones are deleted by Dart).
constexpr size_t kMaxReports = 5;

constexpr wchar_t kDumpFlag[] = L"--in-hang-dump=";
constexpr size_t kDumpFlagLength = ARRAYSIZE(kDumpFlag) - 1;
// The crash report writer: `--in-crash-dump=<pid> <thread id> <address of the
// crashed process's EXCEPTION_POINTERS>`.
constexpr wchar_t kCrashFlag[] = L"--in-crash-dump=";
constexpr size_t kCrashFlagLength = ARRAYSIZE(kCrashFlag) - 1;
// How long a crashing process waits for its report to be written.
constexpr DWORD kCrashDumpTimeoutMs = 20000;

#ifdef FLUTTER_VERSION
constexpr char kAppVersion[] = FLUTTER_VERSION;
#else
constexpr char kAppVersion[] = "";
#endif

// Milliseconds of interrupt time, excluding time the machine spent asleep or
// hibernating — a laptop lid closed for a night is not a hang.
ULONGLONG UnbiasedMs() {
  ULONGLONG t = 0;
  ::QueryUnbiasedInterruptTime(&t);
  return t / 10000;
}

ULONGLONG FileTimeValue(const FILETIME& ft) {
  return (static_cast<ULONGLONG>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
}

// CPU time (kernel + user, 100-ns units).
ULONGLONG ProcessCpu() {
  FILETIME created{}, exited{}, kernel{}, user{};
  if (!::GetProcessTimes(::GetCurrentProcess(), &created, &exited, &kernel,
                         &user)) {
    return 0;
  }
  return FileTimeValue(kernel) + FileTimeValue(user);
}

ULONGLONG ThreadCpu(HANDLE thread) {
  if (thread == nullptr) return 0;
  FILETIME created{}, exited{}, kernel{}, user{};
  if (!::GetThreadTimes(thread, &created, &exited, &kernel, &user)) return 0;
  return FileTimeValue(kernel) + FileTimeValue(user);
}

// Unique to this process: its pid and creation time. Lets Dart tell a report
// from this launch (whose hang may still be open) from an earlier one's,
// even when Windows hands the new process a recycled pid.
std::string LaunchId() {
  FILETIME created{}, exited{}, kernel{}, user{};
  ::GetProcessTimes(::GetCurrentProcess(), &created, &exited, &kernel, &user);
  return std::to_string(::GetCurrentProcessId()) + "-" +
         std::to_string(FileTimeValue(created));
}

// Whether the user is looking at their own desktop: not locked, not on the
// UAC secure desktop, no screensaver. A locked session can stall presents
// without anything being wrong.
bool OnUserDesktop() {
  BOOL saver = FALSE;
  if (::SystemParametersInfoW(SPI_GETSCREENSAVERRUNNING, 0, &saver, 0) &&
      saver) {
    return false;
  }
  HDESK desktop = ::OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
  if (desktop == nullptr) return false;
  wchar_t name[64] = {};
  DWORD needed = 0;
  const bool ours =
      ::GetUserObjectInformationW(desktop, UOI_NAME, name,
                                  static_cast<DWORD>(sizeof(name)), &needed) &&
      _wcsicmp(name, L"Default") == 0;
  ::CloseDesktop(desktop);
  return ours;
}

// Neither call sends the window a message, so both are safe from this thread
// while the window's own thread is stuck.
bool WindowShown(HWND window) {
  return ::IsWindowVisible(window) && !::IsIconic(window);
}

void AppendJsonString(std::string* out, const std::string& text) {
  out->push_back('"');
  for (const char ch : text) {
    const unsigned char c = static_cast<unsigned char>(ch);
    if (c == '"') {
      out->append("\\\"");
    } else if (c == '\\') {
      out->append("\\\\");
    } else if (c < 0x20) {
      char escaped[8];
      snprintf(escaped, sizeof(escaped), "\\u%04x", static_cast<unsigned>(c));
      out->append(escaped);
    } else {
      out->push_back(ch);
    }
  }
  out->push_back('"');
}

// The members of one JSON object, without its braces.
class JsonFields {
 public:
  void Str(const char* key, const std::string& value) {
    Key(key);
    AppendJsonString(&body_, value);
  }
  void Num(const char* key, ULONGLONG value) {
    Key(key);
    body_ += std::to_string(value);
  }
  void Bool(const char* key, bool value) {
    Key(key);
    body_ += value ? "true" : "false";
  }
  void Null(const char* key) {
    Key(key);
    body_ += "null";
  }
  void Raw(const char* key, const std::string& json) {
    Key(key);
    body_ += json;
  }
  const std::string& body() const { return body_; }

 private:
  void Key(const char* key) {
    if (!body_.empty()) body_ += ',';
    AppendJsonString(&body_, key);
    body_ += ':';
  }
  std::string body_;
};

std::string UtcIso(const SYSTEMTIME& st) {
  char text[40];
  snprintf(text, sizeof(text), "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ",
           static_cast<unsigned>(st.wYear), static_cast<unsigned>(st.wMonth),
           static_cast<unsigned>(st.wDay), static_cast<unsigned>(st.wHour),
           static_cast<unsigned>(st.wMinute), static_cast<unsigned>(st.wSecond),
           static_cast<unsigned>(st.wMilliseconds));
  return text;
}

// The display adapters, as a JSON array: name, PCI ids, video memory and the
// user-mode driver version — what a GPU-driver hang is usually filed under.
std::string GpusJson() {
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (FAILED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return "[]";
  std::string out = "[";
  for (UINT i = 0; i < 4; ++i) {
    Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
    if (FAILED(factory->EnumAdapters1(i, &adapter))) break;
    DXGI_ADAPTER_DESC1 desc = {};
    if (FAILED(adapter->GetDesc1(&desc))) continue;
    JsonFields gpu;
    gpu.Str("name", Utf8FromUtf16(desc.Description));
    gpu.Num("vendorId", desc.VendorId);
    gpu.Num("deviceId", desc.DeviceId);
    gpu.Num("videoMemoryMb", desc.DedicatedVideoMemory / (1024 * 1024));
    gpu.Bool("software", (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) != 0);
    LARGE_INTEGER umd = {};
    if (SUCCEEDED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &umd))) {
      char version[48];
      snprintf(version, sizeof(version), "%u.%u.%u.%u",
               static_cast<unsigned>(HIWORD(umd.HighPart)),
               static_cast<unsigned>(LOWORD(umd.HighPart)),
               static_cast<unsigned>(HIWORD(umd.LowPart)),
               static_cast<unsigned>(LOWORD(umd.LowPart)));
      gpu.Str("driverVersion", version);
    }
    if (out.size() > 1) out += ',';
    out += "{" + gpu.body() + "}";
  }
  return out + "]";
}

// %LOCALAPPDATA%\InvoiceNinja\hangs, created if missing. Inside the MSIX
// package the OS redirects this into the package's own LocalCache, for
// reads as well as writes, and removes it on uninstall.
std::wstring ReportsDirectory() {
  wchar_t base[MAX_PATH];
  const DWORD length = ::GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return std::wstring();
  std::wstring dir(base);
  dir += L"\\InvoiceNinja";
  ::CreateDirectoryW(dir.c_str(), nullptr);
  dir += L"\\hangs";
  ::CreateDirectoryW(dir.c_str(), nullptr);
  const DWORD attributes = ::GetFileAttributesW(dir.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return std::wstring();
  }
  return dir;
}

// Deletes the oldest reports of one kind (|prefix|: `hang-` or `crash-`)
// until at most |keep| remain. A report is every file sharing a stem
// (`hang-<utc>-<pid>`), which sorts by time.
void Prune(const std::wstring& dir, size_t keep,
           const wchar_t* prefix = L"hang-") {
  std::set<std::wstring> stems;
  WIN32_FIND_DATAW data = {};
  HANDLE find = ::FindFirstFileW((dir + L"\\" + prefix + L"*").c_str(), &data);
  if (find == INVALID_HANDLE_VALUE) return;
  do {
    const std::wstring name(data.cFileName);
    stems.insert(name.substr(0, name.find(L'.')));
  } while (::FindNextFileW(find, &data));
  ::FindClose(find);
  const wchar_t* const extensions[] = {L".json", L".json.tmp", L".dmp",
                                       L".dmp.tmp"};
  while (stems.size() > keep) {
    const std::wstring stem = *stems.begin();
    stems.erase(stems.begin());
    for (const wchar_t* extension : extensions) {
      ::DeleteFileW((dir + L"\\" + stem + extension).c_str());
    }
  }
}

// Written to a temporary name and moved into place, so Dart never reads half
// a sidecar.
bool WriteFileAtomically(const std::wstring& path, const std::string& body) {
  const std::wstring temp = path + L".tmp";
  HANDLE file = ::CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const BOOL ok = ::WriteFile(file, body.data(), static_cast<DWORD>(body.size()),
                              &written, nullptr);
  ::CloseHandle(file);
  if (!ok || written != body.size()) {
    ::DeleteFileW(temp.c_str());
    return false;
  }
  return ::MoveFileExW(temp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING) !=
         0;
}

// Launches this exe as the dump writer for this process and waits for it.
// Out of process on purpose: MiniDumpWriteDump on its own process suspends
// every other thread, and if one of them holds a lock dbghelp needs (the
// process heap, the loader lock) the dump never finishes — and a hang that
// would have cleared becomes permanent. Returns "" on success, else a code.
std::string WriteDumpOutOfProcess(const std::wstring& path, HANDLE stop_event) {
  wchar_t exe[MAX_PATH * 2];
  const DWORD length = ::GetModuleFileNameW(nullptr, exe, ARRAYSIZE(exe));
  if (length == 0 || length >= ARRAYSIZE(exe)) return "no_exe_path";
  std::wstring command = L"\"";
  command += exe;
  command += L"\" ";
  command += kDumpFlag;
  command += std::to_wstring(::GetCurrentProcessId());
  command += L" \"";
  command += path;
  command += L"\"";
  std::vector<wchar_t> mutable_command(command.begin(), command.end());
  mutable_command.push_back(L'\0');

  STARTUPINFOW startup = {};
  startup.cb = static_cast<DWORD>(sizeof(startup));
  PROCESS_INFORMATION process = {};
  if (!::CreateProcessW(exe, mutable_command.data(), nullptr, nullptr, FALSE,
                        CREATE_NO_WINDOW, nullptr, nullptr, &startup,
                        &process)) {
    return "spawn_failed_" + std::to_string(::GetLastError());
  }
  ::CloseHandle(process.hThread);
  const HANDLE waits[] = {process.hProcess, stop_event};
  const DWORD waited =
      ::WaitForMultipleObjects(stop_event != nullptr ? 2 : 1, waits, FALSE,
                               kDumpTimeoutMs);
  std::string error;
  if (waited == WAIT_OBJECT_0) {
    DWORD code = 1;
    ::GetExitCodeProcess(process.hProcess, &code);
    if (code != 0) error = "writer_exit_" + std::to_string(code);
  } else if (waited == WAIT_OBJECT_0 + 1) {
    error = "stopped";
  } else {
    error = "timeout";
  }
  ::CloseHandle(process.hProcess);
  return error;
}

// The dump writer's body. Exit codes: 0 written, 2 no dbghelp, 3 no
// MiniDumpWriteDump, 4 the target could not be opened, 5 the file could not
// be created, 6 the dump failed.
// Writes |target|'s minidump to |path|, with the crashing thread's context
// when |exception| is given. Same exit codes as WriteMinidump.
int DumpProcess(HANDLE target, DWORD pid, const wchar_t* path,
                MINIDUMP_EXCEPTION_INFORMATION* exception) {
  // System32 only: a dbghelp.dll beside the exe is never loaded.
  HMODULE dbghelp =
      ::LoadLibraryExW(L"dbghelp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (dbghelp == nullptr) return 2;
  using WriteDumpFn = BOOL(WINAPI*)(
      HANDLE, DWORD, HANDLE, MINIDUMP_TYPE, PMINIDUMP_EXCEPTION_INFORMATION,
      PMINIDUMP_USER_STREAM_INFORMATION, PMINIDUMP_CALLBACK_INFORMATION);
  const auto write_dump = reinterpret_cast<WriteDumpFn>(
      ::GetProcAddress(dbghelp, "MiniDumpWriteDump"));
  if (write_dump == nullptr) return 3;
  HANDLE file = ::CreateFileW(path, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return 5;
  // Every thread's registers and stack, the module list (what a symbolicator
  // needs), unloaded modules, and per-thread CPU times — which say whether a
  // stuck thread is spinning or waiting. Deliberately NOT
  // MiniDumpWithIndirectlyReferencedMemory, process/thread data (the PEB
  // carries the environment block) or handle data (open file names): each
  // pulls in heap memory or paths that can hold the user's business data,
  // and none of it changes the answer to "where is each thread stuck".
  const auto type = static_cast<MINIDUMP_TYPE>(
      MiniDumpWithThreadInfo | MiniDumpWithUnloadedModules |
      MiniDumpIgnoreInaccessibleMemory);
  const BOOL ok =
      write_dump(target, pid, file, type, exception, nullptr, nullptr);
  ::CloseHandle(file);
  if (!ok) {
    ::DeleteFileW(path);
    return 6;
  }
  return 0;
}

int WriteMinidump(DWORD pid, const wchar_t* path) {
  HANDLE target =
      ::OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid);
  if (target == nullptr) return 4;
  const int code = DumpProcess(target, pid, path, nullptr);
  ::CloseHandle(target);
  return code;
}

std::string Hex(ULONGLONG value) {
  char text[24];
  snprintf(text, sizeof(text), "0x%llX", value);
  return text;
}

// The module of |target| holding |address|: its file name and the offset in
// it, which is what a crash is filed under.
bool ModuleAt(HANDLE target, ULONGLONG address, std::string* name,
              ULONGLONG* offset) {
  HMODULE modules[1024];
  DWORD needed = 0;
  if (!::EnumProcessModulesEx(target, modules, sizeof(modules), &needed,
                              LIST_MODULES_ALL)) {
    return false;
  }
  const DWORD count = std::min(static_cast<DWORD>(needed / sizeof(HMODULE)),
                               static_cast<DWORD>(ARRAYSIZE(modules)));
  for (DWORD i = 0; i < count; ++i) {
    MODULEINFO info = {};
    if (!::GetModuleInformation(target, modules[i], &info, sizeof(info))) {
      continue;
    }
    const auto base = reinterpret_cast<ULONGLONG>(info.lpBaseOfDll);
    if (address < base || address >= base + info.SizeOfImage) continue;
    wchar_t file[MAX_PATH] = {};
    if (::GetModuleBaseNameW(target, modules[i], file, MAX_PATH) == 0) {
      return false;
    }
    *name = Utf8FromUtf16(file);
    *offset = address - base;
    return true;
  }
  return false;
}

// The crash report writer's body (`--in-crash-dump=`): a minidump of the
// crashed process |pid| with its crashing thread's context, and a sidecar
// saying what crashed where. Exit codes as WriteMinidump's, plus 7 no
// reports folder; the sidecar is written whenever the folder exists, with
// `dumpError` when the dump failed.
int WriteCrashReport(DWORD pid, DWORD thread_id, ULONGLONG pointers_address) {
  const std::wstring dir = ReportsDirectory();
  if (dir.empty()) return 7;
  Prune(dir, kMaxReports - 1, L"crash-");
  HANDLE target =
      ::OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid);
  if (target == nullptr) return 4;

  SYSTEMTIME st = {};
  ::GetSystemTime(&st);
  wchar_t stem[64];
  swprintf_s(stem, ARRAYSIZE(stem), L"crash-%04u%02u%02u-%02u%02u%02u-%lu",
             static_cast<unsigned>(st.wYear), static_cast<unsigned>(st.wMonth),
             static_cast<unsigned>(st.wDay), static_cast<unsigned>(st.wHour),
             static_cast<unsigned>(st.wMinute),
             static_cast<unsigned>(st.wSecond), pid);

  JsonFields facts;
  facts.Num("schema", 1);
  facts.Str("kind", "crash");
  facts.Str("detectedAt", UtcIso(st));
  facts.Str("appVersion", kAppVersion);
  FILETIME created{}, exited{}, kernel{}, user{};
  if (::GetProcessTimes(target, &created, &exited, &kernel, &user)) {
    // The crashed process's LaunchId(), which is never this one's.
    facts.Str("launchId",
              std::to_string(pid) + "-" + std::to_string(FileTimeValue(created)));
    FILETIME now_ft{};
    ::GetSystemTimeAsFileTime(&now_ft);
    facts.Num("processUptimeMs",
              (FileTimeValue(now_ft) - FileTimeValue(created)) / 10000);
  }
  facts.Num("pid", pid);
  facts.Num("threadId", thread_id);

  // What was thrown, read out of the crashed process.
  EXCEPTION_POINTERS pointers = {};
  EXCEPTION_RECORD record = {};
  SIZE_T read = 0;
  const bool have_record =
      ::ReadProcessMemory(target,
                          reinterpret_cast<LPCVOID>(pointers_address),
                          &pointers, sizeof(pointers), &read) &&
      read == sizeof(pointers) && pointers.ExceptionRecord != nullptr &&
      ::ReadProcessMemory(target, pointers.ExceptionRecord, &record,
                          sizeof(record), &read) &&
      read == sizeof(record);
  if (have_record) {
    facts.Str("exceptionCode", Hex(record.ExceptionCode));
    const auto address = reinterpret_cast<ULONGLONG>(record.ExceptionAddress);
    std::string module;
    ULONGLONG offset = 0;
    if (ModuleAt(target, address, &module, &offset)) {
      facts.Str("module", module);
      facts.Str("moduleOffset", Hex(offset));
    } else {
      facts.Null("module");
    }
    // For an access violation or an in-page error: whether it read, wrote or
    // ran code, and whether at an address next to zero (a null pointer).
    if ((record.ExceptionCode == EXCEPTION_ACCESS_VIOLATION ||
         record.ExceptionCode == EXCEPTION_IN_PAGE_ERROR) &&
        record.NumberParameters >= 2) {
      const ULONG_PTR access = record.ExceptionInformation[0];
      facts.Str("access", access == 0   ? "read"
                          : access == 1 ? "write"
                          : access == 8 ? "execute"
                                        : std::to_string(access));
      facts.Bool("nearNull", record.ExceptionInformation[1] < 0x10000);
    }
  }
  PROCESS_MEMORY_COUNTERS_EX memory = {};
  memory.cb = static_cast<DWORD>(sizeof(memory));
  if (::GetProcessMemoryInfo(target,
                             reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory),
                             static_cast<DWORD>(sizeof(memory)))) {
    facts.Num("privateBytes", memory.PrivateUsage);
  }
  facts.Raw("gpus", GpusJson());

  const std::wstring dump = dir + L"\\" + stem + L".dmp";
  const std::wstring dump_temp = dump + L".tmp";
  MINIDUMP_EXCEPTION_INFORMATION exception = {};
  exception.ThreadId = thread_id;
  exception.ExceptionPointers =
      reinterpret_cast<PEXCEPTION_POINTERS>(pointers_address);
  // The pointers are the crashed process's, not this one's.
  exception.ClientPointers = TRUE;
  const int code = DumpProcess(target, pid, dump_temp.c_str(),
                               have_record ? &exception : nullptr);
  ::CloseHandle(target);
  std::string error = code == 0 ? "" : "writer_exit_" + std::to_string(code);
  if (error.empty() && !::MoveFileExW(dump_temp.c_str(), dump.c_str(),
                                      MOVEFILE_REPLACE_EXISTING)) {
    error = "rename_failed";
  }
  if (error.empty()) {
    facts.Str("dump", Utf8FromUtf16((std::wstring(stem) + L".dmp").c_str()));
    WIN32_FILE_ATTRIBUTE_DATA info = {};
    if (::GetFileAttributesExW(dump.c_str(), GetFileExInfoStandard, &info)) {
      facts.Num("dumpBytes", (static_cast<ULONGLONG>(info.nFileSizeHigh) << 32) |
                                 info.nFileSizeLow);
    }
  } else {
    ::DeleteFileW(dump_temp.c_str());
    facts.Null("dump");
    facts.Str("dumpError", error);
  }
  WriteFileAtomically(dir + L"\\" + stem + L".json",
                      "{" + facts.body() + "}");
  return code;
}

// Set up once, while the process is healthy, so the crash filter allocates
// nothing: the heap may be what broke.
std::atomic<bool> g_crash_reports{false};
std::atomic<bool> g_crashing{false};
LPTOP_LEVEL_EXCEPTION_FILTER g_previous_filter = nullptr;
wchar_t g_crash_exe[MAX_PATH * 2] = {};
// `"<exe>" --in-crash-dump=<pid> `, which the filter completes.
wchar_t g_crash_command[MAX_PATH * 2 + 64] = {};
size_t g_crash_command_length = 0;

// Appends |value| in decimal to |out| (at |*length|), within |capacity|.
void AppendNumber(wchar_t* out, size_t* length, size_t capacity,
                  ULONGLONG value) {
  wchar_t digits[24];
  size_t count = 0;
  do {
    digits[count++] = static_cast<wchar_t>(L'0' + value % 10);
    value /= 10;
  } while (value != 0 && count < ARRAYSIZE(digits));
  while (count > 0 && *length + 1 < capacity) out[(*length)++] = digits[--count];
  out[*length] = L'\0';
}

// The process-wide last chance for an exception nothing handled, on any
// thread. Runs the report writer (only under the user's opt-in, and once)
// and then lets Windows carry on as before: the previous filter, else Windows
// Error Reporting, which the Microsoft Store's crash numbers come from.
LONG WINAPI CrashFilter(EXCEPTION_POINTERS* info) {
  if (info != nullptr && g_crash_reports.load() && !g_crashing.exchange(true)) {
    wchar_t command[ARRAYSIZE(g_crash_command)];
    wmemcpy(command, g_crash_command, g_crash_command_length + 1);
    size_t length = g_crash_command_length;
    AppendNumber(command, &length, ARRAYSIZE(command), ::GetCurrentThreadId());
    if (length + 1 < ARRAYSIZE(command)) command[length++] = L' ';
    AppendNumber(command, &length, ARRAYSIZE(command),
                 reinterpret_cast<ULONGLONG>(info));
    STARTUPINFOW startup = {};
    startup.cb = static_cast<DWORD>(sizeof(startup));
    PROCESS_INFORMATION process = {};
    if (::CreateProcessW(g_crash_exe, command, nullptr, nullptr, FALSE,
                         CREATE_NO_WINDOW, nullptr, nullptr, &startup,
                         &process)) {
      ::WaitForSingleObject(process.hProcess, kCrashDumpTimeoutMs);
      ::CloseHandle(process.hThread);
      ::CloseHandle(process.hProcess);
    }
  }
  if (g_previous_filter != nullptr) return g_previous_filter(info);
  return EXCEPTION_CONTINUE_SEARCH;
}

void InstallCrashFilter() {
  static bool installed = false;
  if (installed) return;
  installed = true;
  const DWORD length =
      ::GetModuleFileNameW(nullptr, g_crash_exe, ARRAYSIZE(g_crash_exe));
  if (length == 0 || length >= ARRAYSIZE(g_crash_exe)) return;
  std::wstring command = L"\"";
  command += g_crash_exe;
  command += L"\" ";
  command += kCrashFlag;
  command += std::to_wstring(::GetCurrentProcessId());
  command += L" ";
  if (command.size() + 48 >= ARRAYSIZE(g_crash_command)) return;
  wmemcpy(g_crash_command, command.c_str(), command.size() + 1);
  g_crash_command_length = command.size();
  g_previous_filter = ::SetUnhandledExceptionFilter(CrashFilter);
}

bool BoolArg(const flutter::EncodableMap& args, const char* key) {
  const auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return false;
  const auto* value = std::get_if<bool>(&it->second);
  return value != nullptr && *value;
}

}  // namespace

HangWatchdog::HangWatchdog(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), launch_id_(LaunchId()) {
  // Installed now, after the engine and its plugins have set any filter of
  // their own, which this one passes on to.
  InstallCrashFilter();
  ::DuplicateHandle(::GetCurrentProcess(), ::GetCurrentThread(),
                    ::GetCurrentProcess(), &platform_thread_,
                    THREAD_QUERY_LIMITED_INFORMATION, FALSE, 0);
  stop_event_ = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "invoice_ninja/hang_watchdog",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "ping") {
      bool report = false;
      bool frame_pending = false;
      if (const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments())) {
        report = BoolArg(*args, "report");
        frame_pending = BoolArg(*args, "framePending");
      }
      result->Success(flutter::EncodableValue(Heartbeat(report, frame_pending)));
    } else if (call.method_name() == "reportsDirectory") {
      const std::wstring dir = ReportsDirectory();
      if (dir.empty()) {
        result->Success();
        return;
      }
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("directory"),
           flutter::EncodableValue(Utf8FromUtf16(dir.c_str()))},
          {flutter::EncodableValue("launchId"),
           flutter::EncodableValue(launch_id_)},
      }));
    } else {
      result->NotImplemented();
    }
  });
}

HangWatchdog::~HangWatchdog() {
  channel_ = nullptr;
  if (stop_event_ != nullptr) ::SetEvent(stop_event_);
  if (worker_.joinable()) worker_.join();
  if (stop_event_ != nullptr) ::CloseHandle(stop_event_);
  if (platform_thread_ != nullptr) ::CloseHandle(platform_thread_);
}

bool HangWatchdog::Heartbeat(bool report, bool frame_pending) {
  bool start = false;
  bool ready = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    report_ = report;
    frame_pending_ = frame_pending;
    // A crash is written down under the same opt-in as a freeze.
    g_crash_reports.store(report);
    ++pings_;
    ready = ready_;
    ready_ = false;
    if (!started_ && stop_event_ != nullptr) {
      started_ = true;
      start = true;
    }
  }
  // Armed by the first heartbeat, so a slow boot is never a hang, and a
  // build whose Dart side never pings (debug) runs no thread at all.
  if (start) worker_ = std::thread(&HangWatchdog::Run, this);
  return ready;
}

void HangWatchdog::Run() {
  gpus_json_ = GpusJson();
  ULONGLONG last = UnbiasedMs();
  while (::WaitForSingleObject(stop_event_, kTickMs) == WAIT_TIMEOUT) {
    const ULONGLONG now = UnbiasedMs();
    const ULONGLONG delta = std::min(now - last, kMaxTickDeltaMs);
    last = now;
    Tick(now, delta);
  }
}

void HangWatchdog::Tick(ULONGLONG now_ms, ULONGLONG delta_ms) {
  // Outside the lock: OnUserDesktop opens a desktop handle.
  const bool shown =
      WindowShown(window_) && OnUserDesktop() && !::IsDebuggerPresent();
  Kind detected = Kind::kNone;
  ULONGLONG stalled = 0;
  bool report = false;
  bool recovered = false;
  CpuMark mark;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    const bool pinged = pings_ != seen_pings_;
    seen_pings_ = pings_;
    if (pinged) {
      silent_ms_ = 0;
      const CpuMark now_mark{now_ms, ProcessCpu(), ThreadCpu(platform_thread_)};
      ui_mark_ = now_mark;
      if (!frame_pending_) {
        raster_ms_ = 0;
        raster_mark_ = now_mark;
      }
    } else if (shown) {
      silent_ms_ += delta_ms;
    }
    // On every tick, not only those a heartbeat landed on (it is half as
    // frequent as the tick) — but only while heartbeats are arriving: once
    // they stop, |frame_pending_| is stale and the stall is the UI's.
    if (frame_pending_ && shown && silent_ms_ < kRasterNeedsPingsMs) {
      raster_ms_ += delta_ms;
    }

    if (kind_ == Kind::kNone) {
      if (silent_ms_ >= kHangThresholdMs) {
        detected = Kind::kUi;
        stalled = silent_ms_;
        mark = ui_mark_;
      } else if (raster_ms_ >= kHangThresholdMs) {
        detected = Kind::kRaster;
        stalled = raster_ms_;
        mark = raster_mark_;
      }
      if (detected != Kind::kNone) {
        kind_ = detected;
        hang_started_ms_ = now_ms - stalled;
        report = report_;
      }
    } else {
      // Over once the heartbeat is back — for a raster stall, once it also
      // says the frame got through.
      recovered = pinged && (kind_ == Kind::kUi || !frame_pending_);
      if (recovered) {
        kind_ = Kind::kNone;
        raster_ms_ = 0;
      }
    }
  }

  if (detected != Kind::kNone) {
    stem_.clear();
    if (report) Record(detected, stalled, mark, now_ms);
    return;
  }
  if (stem_.empty()) return;
  if (recovered) {
    recovered_ = true;
    duration_ms_ = now_ms - hang_started_ms_;
    const bool wrote = WriteSidecar();
    stem_.clear();
    if (wrote) {
      std::lock_guard<std::mutex> lock(mutex_);
      ready_ = true;
    }
  } else if (now_ms - last_rewrite_ms_ >= kRewriteEveryMs) {
    duration_ms_ = now_ms - hang_started_ms_;
    WriteSidecar();
  }
}

void HangWatchdog::Record(Kind kind, ULONGLONG stalled_ms, const CpuMark& mark,
                          ULONGLONG now_ms) {
  dir_ = ReportsDirectory();
  if (dir_.empty()) return;
  Prune(dir_, kMaxReports - 1);

  SYSTEMTIME st = {};
  ::GetSystemTime(&st);
  wchar_t stem[64];
  swprintf_s(stem, ARRAYSIZE(stem), L"hang-%04u%02u%02u-%02u%02u%02u-%lu",
             static_cast<unsigned>(st.wYear), static_cast<unsigned>(st.wMonth),
             static_cast<unsigned>(st.wDay), static_cast<unsigned>(st.wHour),
             static_cast<unsigned>(st.wMinute),
             static_cast<unsigned>(st.wSecond), ::GetCurrentProcessId());

  // The facts, read before the dump — none of these calls sends the window a
  // message, so none can block on the stuck thread.
  JsonFields facts;
  facts.Num("schema", 1);
  facts.Str("kind", kind == Kind::kUi ? "ui" : "raster");
  facts.Str("detectedAt", UtcIso(st));
  facts.Str("appVersion", kAppVersion);
  facts.Str("launchId", launch_id_);
  facts.Num("pid", ::GetCurrentProcessId());
  facts.Num("thresholdMs", kHangThresholdMs);
  facts.Num("stalledMs", stalled_ms);
  // Whether Windows itself sees the message loop as hung (no message pumped
  // for 5 s): true points at the platform thread, false while the heartbeat
  // stopped points at the Dart UI thread on its own.
  facts.Bool("messageLoopHung", ::IsHungAppWindow(window_) != FALSE);
  facts.Bool("windowMaximized", ::IsZoomed(window_) != FALSE);
  facts.Bool("windowForeground", ::GetForegroundWindow() == window_);
  RECT rect = {};
  if (::GetWindowRect(window_, &rect)) {
    facts.Num("windowWidth", static_cast<ULONGLONG>(rect.right - rect.left));
    facts.Num("windowHeight", static_cast<ULONGLONG>(rect.bottom - rect.top));
  }
  facts.Num("windowDpi", ::GetDpiForWindow(window_));
  facts.Num("monitorCount",
            static_cast<ULONGLONG>(::GetSystemMetrics(SM_CMONITORS)));
  // CPU burnt since the last healthy heartbeat: a platform thread near
  // 100% of cpuWindowMs is spinning; near zero, it is waiting on something.
  facts.Num("cpuWindowMs", now_ms - mark.at_ms);
  facts.Num("processCpuMs", (ProcessCpu() - mark.process) / 10000);
  facts.Num("platformThreadCpuMs",
            (ThreadCpu(platform_thread_) - mark.thread) / 10000);
  facts.Num("processors", ::GetActiveProcessorCount(ALL_PROCESSOR_GROUPS));
  PROCESS_MEMORY_COUNTERS_EX memory = {};
  memory.cb = static_cast<DWORD>(sizeof(memory));
  if (::GetProcessMemoryInfo(::GetCurrentProcess(),
                             reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory),
                             static_cast<DWORD>(sizeof(memory)))) {
    facts.Num("privateBytes", memory.PrivateUsage);
    facts.Num("workingSetBytes", memory.WorkingSetSize);
  }
  FILETIME created{}, exited{}, kernel{}, user{};
  FILETIME now_ft{};
  ::GetSystemTimeAsFileTime(&now_ft);
  if (::GetProcessTimes(::GetCurrentProcess(), &created, &exited, &kernel,
                        &user)) {
    facts.Num("processUptimeMs",
              (FileTimeValue(now_ft) - FileTimeValue(created)) / 10000);
  }
  facts.Raw("gpus", gpus_json_);

  stem_ = stem;
  const std::wstring dump = dir_ + L"\\" + stem_ + L".dmp";
  const std::wstring dump_temp = dump + L".tmp";
  std::string error = WriteDumpOutOfProcess(dump_temp, stop_event_);
  if (error.empty() &&
      !::MoveFileExW(dump_temp.c_str(), dump.c_str(),
                     MOVEFILE_REPLACE_EXISTING)) {
    error = "rename_failed";
  }
  if (error.empty()) {
    facts.Str("dump", Utf8FromUtf16((stem_ + L".dmp").c_str()));
    WIN32_FILE_ATTRIBUTE_DATA info = {};
    if (::GetFileAttributesExW(dump.c_str(), GetFileExInfoStandard, &info)) {
      facts.Num("dumpBytes", (static_cast<ULONGLONG>(info.nFileSizeHigh) << 32) |
                                 info.nFileSizeLow);
    }
  } else {
    // Fails harmlessly while a timed-out writer still has it open; Prune
    // collects it later.
    ::DeleteFileW(dump_temp.c_str());
    facts.Null("dump");
    facts.Str("dumpError", error);
  }

  facts_json_ = facts.body();
  recovered_ = false;
  duration_ms_ = UnbiasedMs() - hang_started_ms_;
  WriteSidecar();
}

bool HangWatchdog::WriteSidecar() {
  std::string body = "{" + facts_json_;
  body += ",\"recovered\":";
  body += recovered_ ? "true" : "false";
  body += ",\"durationMs\":" + std::to_string(duration_ms_) + "}";
  last_rewrite_ms_ = UnbiasedMs();
  return WriteFileAtomically(dir_ + L"\\" + stem_ + L".json", body);
}

bool RunHangDumpWriterIfRequested(int* exit_code) {
  int argc = 0;
  LPWSTR* argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return false;
  bool handled = false;
  if (argc == 3 && wcsncmp(argv[1], kDumpFlag, kDumpFlagLength) == 0) {
    handled = true;
    const DWORD pid =
        static_cast<DWORD>(wcstoul(argv[1] + kDumpFlagLength, nullptr, 10));
    *exit_code = WriteMinidump(pid, argv[2]);
  } else if (argc == 4 &&
             wcsncmp(argv[1], kCrashFlag, kCrashFlagLength) == 0) {
    handled = true;
    const DWORD pid =
        static_cast<DWORD>(wcstoul(argv[1] + kCrashFlagLength, nullptr, 10));
    const DWORD thread_id = static_cast<DWORD>(wcstoul(argv[2], nullptr, 10));
    const ULONGLONG pointers = _wcstoui64(argv[3], nullptr, 10);
    *exit_code = WriteCrashReport(pid, thread_id, pointers);
  }
  ::LocalFree(argv);
  return handled;
}
