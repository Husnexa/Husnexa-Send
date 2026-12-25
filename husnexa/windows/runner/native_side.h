#ifndef RUNNER_NATIVE_SIDE_H_
#define RUNNER_NATIVE_SIDE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <oleidl.h>

#include <memory>
#include <string>
#include <vector>

// What Flutter cannot do by itself on Windows: dialogs, dropping, the clipboard, the icon next to the clock.
// The other end is lib/platform.dart.
class NativeSide {
 public:
  NativeSide(HWND window, flutter::BinaryMessenger* messenger);
  ~NativeSide();

  // True when the message needs nothing more.
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam, LRESULT* result);

  void SendFiles(const std::vector<std::wstring>& paths);
  void SendDrag(bool over);
  void Show();

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void SetTray(bool on);
  void ShowTrayMenu();
  void Quit();

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  ::IDropTarget* drop_target_ = nullptr;
  std::vector<std::wstring> waiting_;
  bool ready_ = false;
  bool stay_ = false;
  bool tray_ = false;
  // The icon should be there, even if Windows could not show it yet.
  bool tray_wanted_ = false;
  bool quitting_ = false;
  std::wstring open_label_ = L"Open";
  std::wstring quit_label_ = L"Quit";
};

// Paths given on the command line. `hidden` is set by --hidden, when Windows starts the app.
std::vector<std::wstring> PathsFromCommandLine(bool* hidden);

// Hands the paths to the window that is already open. False when there is none.
bool HandOver(const std::vector<std::wstring>& paths);

#endif  // RUNNER_NATIVE_SIDE_H_
