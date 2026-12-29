#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "title_bar.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Asks the app to save its tabs before Windows ends the session, and waits
  // (pumping messages, which also runs Dart) until it has or 4 seconds pass.
  void SaveBeforeSessionEnd();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Tells Dart about shutdown and log-off (lib/services/session_end.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      session_end_channel_;

  // Matches the title bar to the app bar (lib/window/title_bar_style.dart).
  std::unique_ptr<TitleBar> title_bar_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
