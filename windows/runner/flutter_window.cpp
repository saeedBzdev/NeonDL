#include "flutter_window.h"

#include <optional>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
// Reads a numeric argument from a map (Dart int or double).
double ArgNum(const flutter::EncodableMap& m, const char* key, double def) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return def;
  if (auto d = std::get_if<double>(&it->second)) return *d;
  if (auto i = std::get_if<int32_t>(&it->second)) return *i;
  if (auto l = std::get_if<int64_t>(&it->second)) return static_cast<double>(*l);
  return def;
}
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

  win_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "neondl/win",
          &flutter::StandardMethodCodec::GetInstance());
  win_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleWinCall(call, std::move(result));
      });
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

void FlutterWindow::HandleWinCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  HWND hwnd = GetHandle();
  if (call.method_name() == "taskbarProgress") {
    // state: 0 none, 1 normal, 2 indeterminate, 3 paused, 4 error;
    // value: 0..1 (ignored for none / indeterminate).
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    int state = args ? static_cast<int>(ArgNum(*args, "state", 0)) : 0;
    double value = args ? ArgNum(*args, "value", 0) : 0;
    if (taskbar_ == nullptr) {
      if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&taskbar_))) ||
          taskbar_ == nullptr || FAILED(taskbar_->HrInit())) {
        if (taskbar_ != nullptr) {
          taskbar_->Release();
          taskbar_ = nullptr;
        }
        result->Success(flutter::EncodableValue(false));
        return;
      }
    }
    TBPFLAG flag = TBPF_NOPROGRESS;
    switch (state) {
      case 1: flag = TBPF_NORMAL; break;
      case 2: flag = TBPF_INDETERMINATE; break;
      case 3: flag = TBPF_PAUSED; break;
      case 4: flag = TBPF_ERROR; break;
      default: flag = TBPF_NOPROGRESS; break;
    }
    if (hwnd != nullptr) {
      taskbar_->SetProgressState(hwnd, flag);
      if (flag == TBPF_NORMAL || flag == TBPF_PAUSED || flag == TBPF_ERROR) {
        if (value < 0) value = 0;
        if (value > 1) value = 1;
        taskbar_->SetProgressValue(hwnd, static_cast<ULONGLONG>(value * 1000),
                                   1000);
      }
    }
    result->Success(flutter::EncodableValue(true));
  } else if (call.method_name() == "bringToFront") {
    if (hwnd != nullptr) {
      if (::IsIconic(hwnd)) ::ShowWindow(hwnd, SW_RESTORE);
      ::ShowWindow(hwnd, SW_SHOW);
      ::SetForegroundWindow(hwnd);
    }
    result->Success(flutter::EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::OnDestroy() {
  if (taskbar_ != nullptr) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
  win_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
