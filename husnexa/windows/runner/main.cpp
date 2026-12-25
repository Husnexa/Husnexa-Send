#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "native_side.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev, _In_ wchar_t* command_line,
                      _In_ int show_command) {
  bool hidden = false;
  std::vector<std::wstring> paths = PathsFromCommandLine(&hidden);
  // A second start only passes its files on and brings the open window up.
  HANDLE only_one = ::CreateMutexW(nullptr, FALSE, L"Local\\HusnexaSend");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    for (int i = 0; i < 100; i++) {
      if (HandOver(paths)) return EXIT_SUCCESS;
      ::Sleep(150);
    }
    return EXIT_FAILURE;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  // Also needed for dropping files.
  ::OleInitialize(nullptr);

  flutter::DartProject project(L"data");
  FlutterWindow window(project, hidden, std::move(paths));

  // Large enough for the whole home page down to the logo, but never larger than the screen.
  RECT area;
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &area, 0);
  double scale = ::GetDpiForSystem() / 96.0;
  double screen_width = (area.right - area.left) / scale, screen_height = (area.bottom - area.top) / scale;
  unsigned width = static_cast<unsigned>((std::min)(1186.0, screen_width * 0.98));
  unsigned height = static_cast<unsigned>((std::min)(1060.0, screen_height * 0.98));
  Win32Window::Point origin(static_cast<unsigned>(area.left / scale + (screen_width - width) / 2),
                            static_cast<unsigned>(area.top / scale + (screen_height - height) / 2));
  if (!window.Create(L"Husnexa Send", origin, Win32Window::Size(width, height))) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::OleUninitialize();
  ::CloseHandle(only_one);
  return EXIT_SUCCESS;
}
