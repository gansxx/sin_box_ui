#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

struct TrayNodeItem {
  std::string id;
  std::string tag;
  bool selected = false;
};

// A window that hosts the Flutter view plus a native Windows system tray menu.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_minimized = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void InstallTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayContextMenu();
  void RestoreAndFocus();
  void UpdateTrayTooltip();
  void HandleTrayMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // The project to run.
  flutter::DartProject project_;
  bool start_minimized_ = false;
  bool minimize_to_tray_ = true;
  bool allow_quit_ = false;
  bool tray_installed_ = false;
  UINT taskbar_created_msg_ = 0;
  NOTIFYICONDATAW nid_ = {};

  bool tray_connected_ = false;
  bool tray_is_zh_ = true;
  std::string tray_routing_mode_ = "rule";
  std::string tray_active_node_;
  std::vector<TrayNodeItem> tray_nodes_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> tray_channel_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
