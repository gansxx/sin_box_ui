#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayCallbackMsg = WM_APP + 101;
constexpr UINT kTrayIconId = 1;

constexpr UINT kCmdShowHide = 1001;
constexpr UINT kCmdToggleConnect = 1002;
constexpr UINT kCmdModeRule = 1010;
constexpr UINT kCmdModeGlobal = 1011;
constexpr UINT kCmdModeDirect = 1012;
constexpr UINT kCmdDiagnostics = 1020;
constexpr UINT kCmdQuit = 1099;
constexpr UINT kCmdNodeBase = 2000;

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return {};
  const int needed = MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      out.data(), needed);
  return out;
}

std::string LookupString(const flutter::EncodableMap& map, const char* key,
                         const std::string& fallback = "") {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it != map.end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) {
      return *s;
    }
  }
  return fallback;
}

bool LookupBool(const flutter::EncodableMap& map, const char* key,
                bool fallback = false) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it != map.end()) {
    if (const auto* b = std::get_if<bool>(&it->second)) {
      return *b;
    }
  }
  return fallback;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized)
    : project_(project), start_minimized_(start_minimized) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");

  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.gansxx.sinboxui/tray",
          &flutter::StandardMethodCodec::GetInstance());
  tray_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleTrayMethodCall(call, std::move(result));
      });

  InstallTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!start_minimized_) {
      this->Show();
    }
  });

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  tray_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::InstallTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ZeroMemory(&nid_, sizeof(nid_));
  nid_.cbSize = sizeof(nid_);
  nid_.hWnd = hwnd;
  nid_.uID = kTrayIconId;
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid_.uCallbackMessage = kTrayCallbackMsg;
  nid_.hIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy_s(nid_.szTip, L"SingBox UI", _TRUNCATE);
  tray_installed_ = Shell_NotifyIconW(NIM_ADD, &nid_) == TRUE;
  UpdateTrayTooltip();
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_installed_) {
    Shell_NotifyIconW(NIM_DELETE, &nid_);
    tray_installed_ = false;
  }
}

void FlutterWindow::UpdateTrayTooltip() {
  if (!tray_installed_) return;
  std::wstring tip;
  if (tray_is_zh_) {
    tip = tray_connected_ ? L"SingBox UI · 已连接" : L"SingBox UI · 未连接";
  } else {
    tip = tray_connected_ ? L"SingBox UI · Connected" : L"SingBox UI · Disconnected";
  }
  if (tray_connected_ && !tray_active_node_.empty()) {
    tip += L" · " + Utf8ToWide(tray_active_node_);
  }
  wcsncpy_s(nid_.szTip, tip.c_str(), _TRUNCATE);
  nid_.uFlags = NIF_TIP;
  Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void FlutterWindow::RestoreAndFocus() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ShowWindow(hwnd, SW_SHOW);
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  SetForegroundWindow(hwnd);
}

void FlutterWindow::HandleTrayMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "updateState") {
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      tray_connected_ = LookupBool(*map, "connected", tray_connected_);
      tray_routing_mode_ = LookupString(*map, "routingMode", tray_routing_mode_);
      tray_active_node_ = LookupString(*map, "activeNode", tray_active_node_);
      minimize_to_tray_ = LookupBool(*map, "minimizeToTray", minimize_to_tray_);
      tray_is_zh_ = LookupBool(*map, "isZh", tray_is_zh_);

      tray_nodes_.clear();
      const auto it = map->find(flutter::EncodableValue("nodes"));
      if (it != map->end()) {
        if (const auto* list = std::get_if<flutter::EncodableList>(&it->second)) {
          for (const auto& entry : *list) {
            if (const auto* nm = std::get_if<flutter::EncodableMap>(&entry)) {
              TrayNodeItem item;
              item.id = LookupString(*nm, "id");
              item.tag = LookupString(*nm, "tag");
              item.selected = LookupBool(*nm, "selected");
              if (!item.id.empty() && !item.tag.empty()) {
                tray_nodes_.push_back(std::move(item));
              }
            }
          }
        }
      }
      UpdateTrayTooltip();
    }
    result->Success();
    return;
  }
  if (method == "showWindow") {
    RestoreAndFocus();
    result->Success();
    return;
  }
  if (method == "hideWindow") {
    HWND hwnd = GetHandle();
    if (hwnd) ShowWindow(hwnd, SW_HIDE);
    result->Success();
    return;
  }
  if (method == "quitApp") {
    allow_quit_ = true;
    RemoveTrayIcon();
    HWND hwnd = GetHandle();
    if (hwnd) {
      DestroyWindow(hwnd);
    }
    result->Success();
    return;
  }
  result->NotImplemented();
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  const bool zh = tray_is_zh_;
  std::wstring statusText = zh
      ? (tray_connected_ ? L"状态：已连接" : L"状态：未连接")
      : (tray_connected_ ? L"Status: Connected" : L"Status: Disconnected");
  if (!tray_active_node_.empty()) {
    statusText += L" · " + Utf8ToWide(tray_active_node_);
  }
  AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, statusText.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  const bool visible = IsWindowVisible(hwnd) == TRUE;
  AppendMenuW(menu, MF_STRING, kCmdShowHide,
              zh ? (visible ? L"隐藏主窗口" : L"显示主窗口")
                 : (visible ? L"Hide Window" : L"Show Window"));
  AppendMenuW(menu, MF_STRING, kCmdToggleConnect,
              zh ? (tray_connected_ ? L"断开连接" : L"立即连接")
                 : (tray_connected_ ? L"Disconnect" : L"Connect"));

  HMENU modeMenu = CreatePopupMenu();
  if (modeMenu) {
    AppendMenuW(modeMenu,
                MF_STRING | (tray_routing_mode_ == "rule" ? MF_CHECKED : 0),
                kCmdModeRule, zh ? L"规则分流 (Rule)" : L"Rule");
    AppendMenuW(modeMenu,
                MF_STRING | (tray_routing_mode_ == "global" ? MF_CHECKED : 0),
                kCmdModeGlobal, zh ? L"全局代理 (Global)" : L"Global");
    AppendMenuW(modeMenu,
                MF_STRING | (tray_routing_mode_ == "direct" ? MF_CHECKED : 0),
                kCmdModeDirect, zh ? L"全部直连 (Direct)" : L"Direct");
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(modeMenu),
                zh ? L"路由模式" : L"Routing Mode");
  }

  if (!tray_nodes_.empty()) {
    HMENU nodeMenu = CreatePopupMenu();
    if (nodeMenu) {
      const size_t maxCount = std::min<size_t>(tray_nodes_.size(), 15);
      for (size_t i = 0; i < maxCount; ++i) {
        const auto& n = tray_nodes_[i];
        AppendMenuW(nodeMenu, MF_STRING | (n.selected ? MF_CHECKED : 0),
                    kCmdNodeBase + static_cast<UINT>(i),
                    Utf8ToWide(n.tag).c_str());
      }
      AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(nodeMenu),
                  zh ? L"快速切换节点" : L"Switch Node");
    }
  }

  AppendMenuW(menu, MF_STRING, kCmdDiagnostics,
              zh ? L"一键网络诊断" : L"Network Diagnostics");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdQuit, zh ? L"退出 SingBox UI" : L"Quit");

  POINT pt = {};
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd);
  const UINT cmd = static_cast<UINT>(TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0, hwnd,
      nullptr));
  PostMessageW(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  if (cmd == kCmdShowHide) {
    if (visible) {
      ShowWindow(hwnd, SW_HIDE);
    } else {
      RestoreAndFocus();
    }
  } else if (cmd == kCmdToggleConnect && tray_channel_) {
    tray_channel_->InvokeMethod("onToggleConnect", nullptr);
  } else if (cmd == kCmdModeRule && tray_channel_) {
    tray_channel_->InvokeMethod(
        "onSwitchRoutingMode",
        std::make_unique<flutter::EncodableValue>("rule"));
  } else if (cmd == kCmdModeGlobal && tray_channel_) {
    tray_channel_->InvokeMethod(
        "onSwitchRoutingMode",
        std::make_unique<flutter::EncodableValue>("global"));
  } else if (cmd == kCmdModeDirect && tray_channel_) {
    tray_channel_->InvokeMethod(
        "onSwitchRoutingMode",
        std::make_unique<flutter::EncodableValue>("direct"));
  } else if (cmd >= kCmdNodeBase && cmd < kCmdNodeBase + tray_nodes_.size() &&
             tray_channel_) {
    const auto& selectedNode = tray_nodes_[cmd - kCmdNodeBase];
    tray_channel_->InvokeMethod(
        "onSelectNode",
        std::make_unique<flutter::EncodableValue>(selectedNode.id));
  } else if (cmd == kCmdDiagnostics && tray_channel_) {
    RestoreAndFocus();
    tray_channel_->InvokeMethod("onOpenDiagnostics", nullptr);
  } else if (cmd == kCmdQuit) {
    if (tray_channel_) {
      tray_channel_->InvokeMethod("onQuitRequested", nullptr);
    } else {
      allow_quit_ = true;
      DestroyWindow(hwnd);
    }
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    InstallTrayIcon();
    return 0;
  }

  switch (message) {
    case WM_CLOSE:
      if (minimize_to_tray_ && !allow_quit_) {
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
    case kTrayCallbackMsg:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        RestoreAndFocus();
        return 0;
      }
      if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
        ShowTrayContextMenu();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
