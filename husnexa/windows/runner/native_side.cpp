#include "native_side.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <objidl.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wrl/client.h>

#include <algorithm>
using std::max;
using std::min;
#include <gdiplus.h>

#include "resource.h"
#include "utils.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT_PTR kQuitTimer = 77;
constexpr UINT_PTR kTrayTimer = 78;
constexpr ULONG_PTR kFilesFromOtherStart = 0x48585344;
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kAppName[] = L"Husnexa Send";

std::wstring Wide(const std::string& text) {
  int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), wide.data(), size);
  return wide;
}

EncodableValue Text(const std::wstring& text) {
  return EncodableValue(Utf8FromUtf16(text.c_str()));
}

EncodableList TextList(const std::vector<std::wstring>& texts) {
  EncodableList list;
  for (const auto& text : texts) list.push_back(Text(text));
  return list;
}

const EncodableValue* Find(const EncodableValue* arguments, const char* key) {
  const auto* map = arguments ? std::get_if<EncodableMap>(arguments) : nullptr;
  if (!map) return nullptr;
  auto it = map->find(EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

std::wstring FindText(const EncodableValue* arguments, const char* key) {
  const auto* value = Find(arguments, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? Wide(*text) : L"";
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR path = nullptr;
  std::wstring result;
  if (SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &path))) result = path;
  CoTaskMemFree(path);
  return result;
}

std::wstring ExePath() {
  std::wstring path(32768, L'\0');
  path.resize(GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size())));
  return path;
}

std::vector<std::wstring> DroppedPaths(HDROP drop) {
  std::vector<std::wstring> paths;
  UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    std::wstring path(DragQueryFileW(drop, i, nullptr, 0), L'\0');
    DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size()) + 1);
    paths.push_back(path);
  }
  return paths;
}

std::vector<std::wstring> PickPaths(HWND owner, bool folders) {
  std::vector<std::wstring> paths;
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&dialog)))) return paths;
  DWORD options = 0;
  dialog->GetOptions(&options);
  options |= FOS_FORCEFILESYSTEM | (folders ? FOS_PICKFOLDERS : FOS_ALLOWMULTISELECT | FOS_FILEMUSTEXIST);
  dialog->SetOptions(options);
  if (dialog->Show(owner) != S_OK) return paths;
  ComPtr<IShellItemArray> items;
  if (FAILED(dialog->GetResults(&items))) return paths;
  DWORD count = 0;
  items->GetCount(&count);
  for (DWORD i = 0; i < count; i++) {
    ComPtr<IShellItem> item;
    PWSTR path = nullptr;
    if (SUCCEEDED(items->GetItemAt(i, &item)) && SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
      paths.push_back(path);
      CoTaskMemFree(path);
    }
  }
  return paths;
}

// Pictures that were pasted days ago have been sent long since.
void ClearOldPictures(const std::wstring& folder) {
  WIN32_FIND_DATAW found;
  HANDLE search = FindFirstFileW((folder + L"Husnexa ????-??-?? ??.??.??.png").c_str(), &found);
  if (search == INVALID_HANDLE_VALUE) return;
  FILETIME now;
  GetSystemTimeAsFileTime(&now);
  auto number = [](FILETIME time) { return (static_cast<ULONGLONG>(time.dwHighDateTime) << 32) | time.dwLowDateTime; };
  constexpr ULONGLONG kThreeDays = 3ULL * 24 * 60 * 60 * 10'000'000;
  do {
    if (number(now) > number(found.ftLastWriteTime) + kThreeDays) DeleteFileW((folder + found.cFileName).c_str());
  } while (FindNextFileW(search, &found));
  FindClose(search);
}

bool PngEncoder(CLSID* id) {
  UINT count = 0, size = 0;
  Gdiplus::GetImageEncodersSize(&count, &size);
  std::vector<BYTE> memory(size);
  auto* encoders = reinterpret_cast<Gdiplus::ImageCodecInfo*>(memory.data());
  Gdiplus::GetImageEncoders(count, size, encoders);
  for (UINT i = 0; i < count; i++) {
    if (wcscmp(encoders[i].MimeType, L"image/png") == 0) {
      *id = encoders[i].Clsid;
      return true;
    }
  }
  return false;
}

// Files from the clipboard, or a copied picture as a new PNG file.
std::vector<std::wstring> PastePaths(HWND window) {
  std::vector<std::wstring> paths;
  if (!OpenClipboard(window)) return paths;
  if (HANDLE drop = GetClipboardData(CF_HDROP)) {
    paths = DroppedPaths(static_cast<HDROP>(drop));
  } else if (HANDLE bitmap = GetClipboardData(CF_BITMAP)) {
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) == Gdiplus::Ok) {
      {
        Gdiplus::Bitmap picture(static_cast<HBITMAP>(bitmap), nullptr);
        wchar_t folder[MAX_PATH + 1];
        GetTempPathW(MAX_PATH + 1, folder);
        ClearOldPictures(folder);
        SYSTEMTIME now;
        GetLocalTime(&now);
        wchar_t name[80];
        swprintf_s(name, L"Husnexa %04d-%02d-%02d %02d.%02d.%02d.png", now.wYear, now.wMonth, now.wDay, now.wHour,
                   now.wMinute, now.wSecond);
        std::wstring path = std::wstring(folder) + name;
        CLSID png;
        if (PngEncoder(&png) && picture.Save(path.c_str(), &png, nullptr) == Gdiplus::Ok) paths.push_back(path);
      }
      Gdiplus::GdiplusShutdown(token);
    }
  }
  CloseClipboard();
  return paths;
}

// Such as "Dell XPS 13". The name of the computer would often tell strangers the name of its owner.
std::wstring Model() {
  auto read = [](const wchar_t* value) {
    wchar_t text[128] = L"";
    DWORD size = sizeof(text);
    RegGetValueW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\BIOS", value, RRF_RT_REG_SZ, nullptr, text, &size);
    std::wstring result = text;
    // Computers built from parts often carry such texts instead of a name.
    for (const wchar_t* empty : {L"O.E.M.", L"System ", L"Default", L"Not Applicable"}) {
      if (StrStrIW(text, empty)) return std::wstring();
    }
    return result;
  };
  std::wstring maker = read(L"SystemManufacturer"), product = read(L"SystemProductName");
  maker = maker.substr(0, maker.find_first_of(L" ,"));
  if (product.empty()) return L"Windows PC";
  return StrStrIW(product.c_str(), maker.c_str()) ? product : maker + L" " + product;
}

bool Reveal(const std::wstring& path) {
  if (!PathFileExistsW(path.c_str())) return false;
  PIDLIST_ABSOLUTE item = nullptr;
  if (FAILED(SHParseDisplayName(path.c_str(), nullptr, &item, 0, nullptr))) return false;
  HRESULT result = SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  CoTaskMemFree(item);
  return SUCCEEDED(result);
}

bool Open(const std::wstring& path) {
  if (!PathFileExistsW(path.c_str())) return false;
  return reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}

bool Autostart(const bool* set) {
  if (set && *set) {
    std::wstring command = L"\"" + ExePath() + L"\" --hidden";
    RegSetKeyValueW(HKEY_CURRENT_USER, kRunKey, kAppName, REG_SZ, command.c_str(),
                    static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  } else if (set) {
    RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kAppName);
  }
  return RegGetValueW(HKEY_CURRENT_USER, kRunKey, kAppName, RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

// Takes files that are dropped on the window.
class DropTarget : public IDropTarget {
 public:
  explicit DropTarget(NativeSide* owner) : owner_(owner) {}
  virtual ~DropTarget() = default;

  IFACEMETHODIMP QueryInterface(REFIID id, void** object) override {
    if (id == IID_IUnknown || id == IID_IDropTarget) {
      *object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }
  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&count_); }
  IFACEMETHODIMP_(ULONG) Release() override {
    ULONG count = InterlockedDecrement(&count_);
    if (count == 0) delete this;
    return count;
  }
  IFACEMETHODIMP DragEnter(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    has_files_ = data->QueryGetData(&format) == S_OK;
    *effect = has_files_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    if (has_files_) owner_->SendDrag(true);
    return S_OK;
  }
  IFACEMETHODIMP DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = has_files_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
  }
  IFACEMETHODIMP DragLeave() override {
    owner_->SendDrag(false);
    return S_OK;
  }
  IFACEMETHODIMP Drop(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    *effect = DROPEFFECT_NONE;
    owner_->SendDrag(false);
    FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium;
    if (data->GetData(&format, &medium) != S_OK) return S_OK;
    owner_->SendFiles(DroppedPaths(static_cast<HDROP>(medium.hGlobal)));
    ReleaseStgMedium(&medium);
    *effect = DROPEFFECT_COPY;
    return S_OK;
  }

 private:
  NativeSide* owner_;
  volatile LONG count_ = 1;
  bool has_files_ = false;
};

}  // namespace

NativeSide::NativeSide(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "husnexa", &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) { Handle(call, std::move(result)); });
  drop_target_ = new DropTarget(this);
  RegisterDragDrop(window_, drop_target_);
}

NativeSide::~NativeSide() {
  SetTray(false);
  RevokeDragDrop(window_);
  drop_target_->Release();
}

void NativeSide::Handle(const flutter::MethodCall<EncodableValue>& call,
                        std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const EncodableValue* arguments = call.arguments();
  const auto* text = arguments ? std::get_if<std::string>(arguments) : nullptr;

  if (method == "info") {
    EncodableMap map;
    map[EncodableValue("home")] = Text(KnownFolder(FOLDERID_RoamingAppData) + L"\\Husnexa Send");
    map[EncodableValue("downloads")] = Text(KnownFolder(FOLDERID_Downloads));
    map[EncodableValue("pictures")] = Text(KnownFolder(FOLDERID_Pictures));
    map[EncodableValue("videos")] = Text(KnownFolder(FOLDERID_Videos));
    map[EncodableValue("music")] = Text(KnownFolder(FOLDERID_Music));
    map[EncodableValue("model")] = Text(Model());
    result->Success(EncodableValue(map));
  } else if (method == "ready") {
    ready_ = true;
    result->Success();
    if (!waiting_.empty()) SendFiles(std::exchange(waiting_, {}));
  } else if (method == "pickFiles" || method == "pickFolder") {
    result->Success(EncodableValue(TextList(PickPaths(window_, method == "pickFolder"))));
  } else if (method == "chooseFolder") {
    auto paths = PickPaths(window_, true);
    result->Success(paths.empty() ? EncodableValue() : Text(paths[0]));
  } else if (method == "paste") {
    result->Success(EncodableValue(TextList(PastePaths(window_))));
  } else if (method == "open" && text) {
    result->Success(EncodableValue(Open(Wide(*text))));
  } else if (method == "update" && text) {
    // Our own new version, already checked. It opens the app again when it is done.
    result->Success(EncodableValue(reinterpret_cast<INT_PTR>(ShellExecuteW(
                                       nullptr, L"open", Wide(*text).c_str(), L"/SILENT /SUPPRESSMSGBOXES /OPENAPP=1",
                                       nullptr, SW_SHOWNORMAL)) > 32));
  } else if (method == "reveal" && text) {
    result->Success(EncodableValue(Reveal(Wide(*text))));
  } else if (method == "attention") {
    Show();
    result->Success();
  } else if (method == "stay") {
    const auto* on = Find(arguments, "on");
    stay_ = on && std::get<bool>(*on);
    open_label_ = FindText(arguments, "open");
    quit_label_ = FindText(arguments, "quit");
    SetTray(stay_);
    result->Success();
  } else if (method == "autostart") {
    result->Success(EncodableValue(Autostart(arguments ? std::get_if<bool>(arguments) : nullptr)));
  } else if (method == "quit") {
    result->Success();
    Quit();
  } else {
    result->NotImplemented();
  }
}

void NativeSide::SendFiles(const std::vector<std::wstring>& paths) {
  if (paths.empty()) return;
  if (!ready_) {
    waiting_.insert(waiting_.end(), paths.begin(), paths.end());
    return;
  }
  channel_->InvokeMethod("files", std::make_unique<EncodableValue>(TextList(paths)));
}

void NativeSide::SendDrag(bool over) {
  if (ready_) channel_->InvokeMethod("drag", std::make_unique<EncodableValue>(over));
}

void NativeSide::Show() {
  if (IsIconic(window_)) {
    ShowWindow(window_, SW_RESTORE);
  } else {
    ShowWindow(window_, SW_SHOW);
  }
  // Windows may keep the focus where the user is working. Then the window at least comes to the top and blinks.
  SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  SetWindowPos(window_, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  if (!SetForegroundWindow(window_)) {
    FLASHWINFO flash = {sizeof(flash), window_, FLASHW_ALL | FLASHW_TIMERNOFG, 4, 0};
    FlashWindowEx(&flash);
  }
}

void NativeSide::SetTray(bool on) {
  tray_wanted_ = on;
  if (on == tray_) return;
  NOTIFYICONDATAW icon = {};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window_;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                             GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  wcscpy_s(icon.szTip, kAppName);
  tray_ = on && Shell_NotifyIconW(NIM_ADD, &icon);
  if (!on) Shell_NotifyIconW(NIM_DELETE, &icon);
  // Right after the sign-in the taskbar may not be ready.
  if (on && !tray_) SetTimer(window_, kTrayTimer, 2000, nullptr);
}

void NativeSide::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, 1, open_label_.c_str());
  AppendMenuW(menu, MF_STRING, 2, quit_label_.c_str());
  POINT at;
  GetCursorPos(&at);
  // Without the focus the menu would not close by itself.
  SetForegroundWindow(window_);
  int choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, at.x, at.y, 0, window_, nullptr);
  DestroyMenu(menu);
  if (choice == 1) Show();
  if (choice == 2) Quit();
}

// Says goodbye to the other devices first, but never waits long.
void NativeSide::Quit() {
  if (quitting_) return;
  quitting_ = true;
  ShowWindow(window_, SW_HIDE);
  SetTimer(window_, kQuitTimer, 1500, nullptr);
  HWND window = window_;
  auto done = [window](const EncodableValue*) { SetTimer(window, kQuitTimer, 1, nullptr); };
  channel_->InvokeMethod("closing", nullptr,
                         std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(done, nullptr, nullptr));
}

bool NativeSide::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam, LRESULT* result) {
  static const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  *result = 0;
  switch (message) {
    case WM_CLOSE:
      if (stay_ && tray_) {
        ShowWindow(window_, SW_HIDE);
      } else {
        Quit();
      }
      return true;
    case WM_TIMER:
      if (wparam == kTrayTimer) {
        KillTimer(window_, kTrayTimer);
        if (tray_wanted_) SetTray(true);
        return true;
      }
      if (wparam != kQuitTimer) return false;
      KillTimer(window_, kQuitTimer);
      DestroyWindow(window_);
      return true;
    case kTrayMessage:
      if (LOWORD(lparam) == WM_LBUTTONUP) Show();
      if (LOWORD(lparam) == WM_RBUTTONUP) ShowTrayMenu();
      return true;
    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<COPYDATASTRUCT*>(lparam);
      if (data->dwData != kFilesFromOtherStart) return false;
      std::wstring all(static_cast<const wchar_t*>(data->lpData), data->cbData / sizeof(wchar_t));
      std::vector<std::wstring> paths;
      for (size_t from = 0, to; from < all.size(); from = to + 1) {
        to = min(all.find(L'\n', from), all.size());
        if (to > from) paths.push_back(all.substr(from, to - from));
      }
      SendFiles(paths);
      Show();
      *result = TRUE;
      return true;
    }
    case WM_GETMINMAXINFO: {
      double scale = GetDpiForWindow(window_) / 96.0;
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize = {static_cast<LONG>(400 * scale), static_cast<LONG>(560 * scale)};
      return true;
    }
  }
  if (message == taskbar_created && tray_wanted_) {
    // Explorer was restarted and has forgotten the icon.
    tray_ = false;
    SetTray(true);
  }
  return false;
}

std::vector<std::wstring> PathsFromCommandLine(bool* hidden) {
  std::vector<std::wstring> paths;
  int count = 0;
  LPWSTR* arguments = CommandLineToArgvW(GetCommandLineW(), &count);
  for (int i = 1; i < count; i++) {
    if (wcscmp(arguments[i], L"--hidden") == 0) {
      *hidden = true;
    } else if (PathFileExistsW(arguments[i])) {
      wchar_t full[32768];
      if (GetFullPathNameW(arguments[i], 32768, full, nullptr)) paths.push_back(full);
    }
  }
  LocalFree(arguments);
  return paths;
}

bool HandOver(const std::vector<std::wstring>& paths) {
  HWND window = FindWindowW(L"HUSNEXA_SEND_WINDOW", nullptr);
  if (!window) return false;
  DWORD process = 0;
  GetWindowThreadProcessId(window, &process);
  AllowSetForegroundWindow(process);
  std::wstring all;
  for (const auto& path : paths) all += path + L"\n";
  COPYDATASTRUCT data = {kFilesFromOtherStart, static_cast<DWORD>(all.size() * sizeof(wchar_t)), all.data()};
  DWORD_PTR answer = 0;
  return SendMessageTimeoutW(window, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG, 5000, &answer) &&
         answer == TRUE;
}
