#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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
  title_bar_ = std::make_unique<TitleBar>(
      flutter_controller_->engine()->messenger(), GetHandle());
  session_end_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "daylight_terminal/session_end",
          &flutter::StandardMethodCodec::GetInstance());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // window_manager controls when the window is shown (see main.dart: it calls
  // show() only after placement finishes and a post-placement frame renders).
  // Showing here on the first frame would show the window before it moves to
  // its final monitor/scale, causing a flash/resize jump (window_manager
  // README: "Make sure you don't call Show() in windows/runner/flutter_window.cpp").

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  title_bar_ = nullptr;
  session_end_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SaveBeforeSessionEnd() {
  if (!session_end_channel_) {
    return;
  }
  auto done = std::make_shared<bool>(false);
  auto result = std::make_unique<
      flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [done](const flutter::EncodableValue*) { *done = true; },
      [done](const std::string&, const std::string&,
             const flutter::EncodableValue*) { *done = true; },
      [done]() { *done = true; });
  session_end_channel_->InvokeMethod("save", nullptr, std::move(result));

  const ULONGLONG deadline = ::GetTickCount64() + 4000;
  while (!*done && ::GetTickCount64() < deadline) {
    MSG msg;
    while (!*done && ::PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) {
        ::PostQuitMessage(static_cast<int>(msg.wParam));
        return;
      }
      ::TranslateMessage(&msg);
      ::DispatchMessage(&msg);
    }
    if (!*done) {
      ::MsgWaitForMultipleObjects(0, nullptr, FALSE, 50, QS_ALLINPUT);
    }
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // First: plugins may consume the messages the title bar needs.
  if (title_bar_) {
    title_bar_->HandleMessage(message, wparam);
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

  switch (message) {
    case WM_QUERYENDSESSION:
      SaveBeforeSessionEnd();
      return TRUE;
    case WM_ENDSESSION:
      if (!wparam && session_end_channel_) {
        session_end_channel_->InvokeMethod("cancel", nullptr);
      }
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
