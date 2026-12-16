#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // NeonDL: single instance. A second launch (Start menu, a toast click
  // while the app runs) brings the existing window to the front instead.
  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\NeonDL.SingleInstance");
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Neon DL");
    if (existing != nullptr) {
      if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
      ::ShowWindow(existing, SW_SHOW);
      ::SetForegroundWindow(existing);
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // NeonDL: default 1100 x 800 (logical), roughly centred on the primary
  // work area; the minimum size is enforced in win32_window.cpp.
  RECT work{0, 0, 1280, 860};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  UINT dpi = FlutterDesktopGetDpiForMonitor(
      ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY));
  double scale = dpi > 0 ? dpi / 96.0 : 1.0;
  int lw = static_cast<int>((work.right - work.left) / scale);
  int lh = static_cast<int>((work.bottom - work.top) / scale);
  int w = lw < 1100 ? lw : 1100;
  int h = lh < 800 ? lh : 800;
  Win32Window::Point origin(
      static_cast<unsigned int>(work.left / scale + (lw - w) / 2),
      static_cast<unsigned int>(work.top / scale + (lh - h) / 2));
  Win32Window::Size size(static_cast<unsigned int>(w),
                         static_cast<unsigned int>(h));
  if (!window.Create(L"Neon DL", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex != nullptr) ::CloseHandle(instance_mutex);
  return EXIT_SUCCESS;
}
