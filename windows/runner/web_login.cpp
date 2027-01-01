#include "web_login.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl.h>
#include <WebView2.h>

#include "utils.h"
#include "win32_window.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Channel = flutter::MethodChannel<Value>;

namespace {
std::string TakeString(LPWSTR text) {
  auto result = Utf8FromUtf16(text);
  CoTaskMemFree(text);
  return result;
}

// Each login owns a separate top-level window. Late COM callbacks only hold
// weak references, so a closed window cannot sign in a subsequent session.
class LoginWindow : public Win32Window,
                    public std::enable_shared_from_this<LoginWindow> {
 public:
  LoginWindow(Channel& channel, const std::string& url, bool csvpn, bool remember)
      : channel_(channel), remember_(remember), url_(url.begin(), url.end()),
        origin_(url.substr(0, url.find('/', url.find("://") + 3)) + "/"),
        teaching_root_(csvpn ? url.substr(0, url.find("/sso/jziotlogin")) + "/" : "") {}

  ~LoginWindow() override { Destroy(); }

  void Open() {
    if (!Create(L"LNU Elytra - \u7f51\u9875\u767b\u5f55", {60, 60}, {1040, 720})) {
      Notify("failed");
      return;
    }
    Show();
    LPWSTR path = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                    nullptr, &path))) {
      Fail();
      return;
    }
    std::wstring folder = std::wstring(path) + L"\\lnuElytra\\WebView2";
    CoTaskMemFree(path);
    auto ready = Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, ICoreWebView2Environment* env) {
          if (auto self = weak.lock(); self && self->GetHandle()) {
            if (FAILED(hr) || !env || FAILED(self->CreateBrowser(env))) self->Fail();
          }
          return S_OK;
        });
    if (FAILED(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, folder.c_str(), nullptr, ready.Get()))) Fail();
  }

  void Silence() { silent_ = true; }
  void Detach() { listening_ = false; }

  void Activate() {
    if (!GetHandle()) return;
    if (IsIconic(GetHandle())) ShowWindow(GetHandle(), SW_RESTORE);
    SetForegroundWindow(GetHandle());
    if (controller_) controller_->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
  }

  void EnterTeaching() {
    if (!listening_ || !view_ || teaching_root_.empty()) return;
    attempted_sso_ = true;
    view_->Navigate(url_.c_str());
  }

  void Sync() {
    if (!listening_ || !view_ || !GetHandle()) return;
    LPWSTR source = nullptr;
    if (FAILED(view_->get_Source(&source))) return;
    const auto current = TakeString(source);
    if (current.rfind(origin_, 0) != 0) return;
    // Portal and identity-provider pages never export a session.
    if (!teaching_root_.empty() && current.rfind(teaching_root_, 0) != 0) {
      Notify("waiting");
      if (!attempted_sso_ && IsPortal(current)) WatchPortal();
      return;
    }
    ComPtr<ICoreWebView2_2> browser;
    ComPtr<ICoreWebView2CookieManager> manager;
    if (FAILED(view_.As(&browser)) || FAILED(browser->get_CookieManager(&manager))) {
      Fail();
      return;
    }
    auto done = Callback<ICoreWebView2GetCookiesCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, ICoreWebView2CookieList* list) {
          auto self = weak.lock();
          if (!self || !self->GetHandle() || !self->listening_) return S_OK;
          if (FAILED(hr) || !list) {
            self->Fail();
            return S_OK;
          }
          UINT count = 0;
          list->get_Count(&count);
          std::string session;
          bool has_id = false;
          const bool vpn = !self->teaching_root_.empty();
          for (UINT i = 0; i < count; ++i) {
            ComPtr<ICoreWebView2Cookie> cookie;
            LPWSTR text = nullptr;
            if (FAILED(list->GetValueAtIndex(i, &cookie)) ||
                FAILED(cookie->get_Name(&text))) continue;
            auto name = TakeString(text);
            if (vpn) {
              if (name != "wengine_vpn_ticketcsvpn_lingnan_edu_cn") continue;
            } else if (name != "JSESSIONID" && name != "X-LB" &&
                       name != "route" && name != "zstack_cookie") continue;
            if (FAILED(cookie->get_Value(&text))) continue;
            auto value = TakeString(text);
            if (value.empty() || value.find_first_of(";\r\n") != std::string::npos) continue;
            if (vpn || name == "JSESSIONID") has_id = true;
            if (!session.empty()) session += "; ";
            session += name + "=" + value;
          }
          if (has_id) self->Notify("session", session);
          else if (vpn) self->Notify("waiting");
          return S_OK;
        });
    if (FAILED(manager->GetCookies(url_.c_str(), done.Get()))) Fail();
  }

 protected:
  LRESULT MessageHandler(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) noexcept override {
    if (msg == WM_SIZE && controller_) controller_->put_Bounds(GetClientArea());
    return Win32Window::MessageHandler(hwnd, msg, wp, lp);
  }

  void OnDestroy() override {
    if (controller_) controller_->Close();
    controller_.Reset();
    receiver_.Reset();
    view_.Reset();
    if (opened_ && !silent_) channel_.InvokeMethod("closed", nullptr);
    opened_ = false;
  }

  bool OnCreate() override {
    opened_ = true;
    return true;
  }

 private:
  bool IsPortal(const std::string& source) const {
    if (teaching_root_.empty() || source.rfind(origin_, 0) != 0) return false;
    // VPN-proxied applications share the portal origin.
    return source.compare(origin_.size(), 4, "http") != 0;
  }

  void WatchPortal() {
    // The card is rendered asynchronously. Only report its presence; never
    // use a page-supplied URL as the SSO destination.
    constexpr auto script = LR"JS((() => {
      if (window.__lnuWatchingPortal) return;
      window.__lnuWatchingPortal = true;
      const matches = () => Array.from(document.querySelectorAll('a.block-group__item'))
        .some(card => {
          const name = card.querySelector('.block-group__item__name');
          const host = card.querySelector('.block-group__item__desc');
          return card.getClientRects().length > 0 &&
            (name?.title || name?.textContent || '').trim() === '\u6559\u52a1' &&
            (host?.title || host?.textContent || '').trim() === 'jw.lingnan.edu.cn';
        });
      const check = () => {
        if (!matches()) return;
        observer.disconnect();
        window.chrome.webview.postMessage('lnu:teaching-ready');
      };
      const observer = new MutationObserver(check);
      observer.observe(document.documentElement, {
        subtree: true, childList: true, characterData: true, attributes: true,
        attributeFilter: ['title', 'class', 'style', 'hidden']
      });
      check();
    })())JS";
    view_->ExecuteScript(script, nullptr);
  }

  void Notify(const char* event, const std::string& text = "") {
    if (listening_) channel_.InvokeMethod(event, std::make_unique<Value>(text));
  }

  void Fail() {
    Notify("failed");
    Detach();
    Destroy();
  }

  HRESULT CreateBrowser(ICoreWebView2Environment* env) {
    ComPtr<ICoreWebView2Environment10> modern;
    ComPtr<ICoreWebView2ControllerOptions> options;
    if (FAILED(env->QueryInterface(IID_PPV_ARGS(&modern))) ||
        FAILED(modern->CreateCoreWebView2ControllerOptions(&options)) ||
        FAILED(options->put_IsInPrivateModeEnabled(!remember_))) return E_FAIL;
    // Keep cookies separate from legacy profiles that may autofill passwords
    // even when password autosave is disabled.
    const std::wstring profile = remember_
        ? (teaching_root_.empty() ? L"TeachingSession" : L"CampusVPNSession")
        : L"Private" + std::to_wstring(GetCurrentProcessId());
    if (FAILED(options->put_ProfileName(profile.c_str()))) return E_FAIL;
    auto ready = Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, ICoreWebView2Controller* controller) {
          if (auto self = weak.lock(); self && self->GetHandle()) {
            if (FAILED(hr) || !controller || FAILED(self->Start(controller))) self->Fail();
          }
          return S_OK;
        });
    return modern->CreateCoreWebView2ControllerWithOptions(
        GetHandle(), options.Get(), ready.Get());
  }

  HRESULT Start(ICoreWebView2Controller* controller) {
    controller_ = controller;
    controller_->put_Bounds(GetClientArea());
    if (FAILED(controller_->get_CoreWebView2(&view_))) return E_FAIL;
    if (!teaching_root_.empty()) {
      EventRegistrationToken token{};
      auto portal = Callback<ICoreWebView2WebMessageReceivedEventHandler>(
          [weak = weak_from_this()](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args) {
            auto self = weak.lock();
            if (!self || !self->listening_ || self->attempted_sso_ || !self->view_)
              return S_OK;
            LPWSTR text = nullptr;
            if (FAILED(args->TryGetWebMessageAsString(&text)) ||
                TakeString(text) != "lnu:teaching-ready") return S_OK;
            if (FAILED(args->get_Source(&text)) || !self->IsPortal(TakeString(text)))
              return S_OK;
            if (FAILED(self->view_->get_Source(&text)) || !self->IsPortal(TakeString(text)))
              return S_OK;
            self->Notify("portalReady");
            return S_OK;
          });
      if (FAILED(view_->add_WebMessageReceived(portal.Get(), &token))) return E_FAIL;
    }
    ComPtr<ICoreWebView2Settings> settings;
    ComPtr<ICoreWebView2Settings4> autofill;
    if (FAILED(view_->get_Settings(&settings)) ||
        FAILED(settings.As(&autofill)) ||
        FAILED(autofill->put_IsPasswordAutosaveEnabled(FALSE)) ||
        FAILED(autofill->put_IsGeneralAutofillEnabled(FALSE))) return E_FAIL;
    // CSVPN portal tiles may use target=_blank or window.open(url).
    // Keep web links in the controller that owns the login flow, even after
    // Flutter has detached the session listener. Never Navigate script URIs.
    EventRegistrationToken popup_token{};
    auto popup = Callback<ICoreWebView2NewWindowRequestedEventHandler>(
        [](ICoreWebView2* sender, ICoreWebView2NewWindowRequestedEventArgs* args) {
          LPWSTR uri = nullptr;
          if (FAILED(args->get_Uri(&uri)) || !uri) return S_OK;
          if (_wcsnicmp(uri, L"https://", 8) == 0 ||
              _wcsnicmp(uri, L"http://", 7) == 0) {
            if (SUCCEEDED(sender->Navigate(uri))) args->put_Handled(TRUE);
          }
          CoTaskMemFree(uri);
          return S_OK;
        });
    if (FAILED(view_->add_NewWindowRequested(popup.Get(), &popup_token)))
      return E_FAIL;

    // CDP is local to this control. No listening port or external browser.
    if (FAILED(view_->GetDevToolsProtocolEventReceiver(L"Page.loadEventFired", &receiver_)))
      return E_FAIL;
    EventRegistrationToken token{};
    auto loaded = Callback<ICoreWebView2DevToolsProtocolEventReceivedEventHandler>(
        [weak = weak_from_this()](ICoreWebView2*, ICoreWebView2DevToolsProtocolEventReceivedEventArgs*) {
          if (auto self = weak.lock()) self->Sync();
          return S_OK;
        });
    if (FAILED(receiver_->add_DevToolsProtocolEventReceived(loaded.Get(), &token)))
      return E_FAIL;
    auto enabled = Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, LPCWSTR) {
          if (auto self = weak.lock(); self && self->view_) {
            if (FAILED(hr) || FAILED(self->view_->Navigate(self->url_.c_str()))) self->Fail();
          }
          return S_OK;
        });
    return view_->CallDevToolsProtocolMethod(L"Page.enable", L"{}", enabled.Get());
  }

  Channel& channel_;
  const bool remember_;
  std::wstring url_;
  std::string origin_;
  std::string teaching_root_;
  bool attempted_sso_ = false;
  bool listening_ = true;
  bool opened_ = false;
  bool silent_ = false;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> view_;
  ComPtr<ICoreWebView2DevToolsProtocolEventReceiver> receiver_;
};
}  // namespace

class WebLogin {
 public:
  explicit WebLogin(flutter::BinaryMessenger* messenger)
      : channel_(messenger, "lnu_elytra/web_login",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, auto result) {
      const auto& method = call.method_name();
      if (method == "open" || method == "openCsvpn") {
        const bool vpn = method == "openCsvpn";
        const auto args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (!args || !args->count(Value("url")) || !args->count(Value("remember"))) {
          result->Error("arguments");
          return;
        }
        const auto url = std::get_if<std::string>(&args->at(Value("url")));
        const auto remember = std::get_if<bool>(&args->at(Value("remember")));
        if (!remember || !url || (url->rfind("https://", 0) && url->rfind("http://", 0)) ||
            (vpn && (url->rfind("https://csvpn.lingnan.edu.cn/http/", 0) != 0 ||
                     url->find("/sso/jziotlogin") == std::string::npos))) {
          result->Error("url");
          return;
        }
        if (window_) window_->Silence();
        window_ = std::make_shared<LoginWindow>(channel_, *url, vpn, *remember);
        window_->Open();
      } else if (method == "stop") {
        if (window_) window_->Detach();
      } else if (method == "close") {
        if (window_) window_->Silence();
        window_.reset();
      } else if (method == "enterTeaching") {
        if (window_) window_->EnterTeaching();
      } else if (method == "sync") {
        if (window_) window_->Sync();
      } else if (method == "focus") {
        if (window_) window_->Activate();
      } else {
        result->NotImplemented();
        return;
      }
      result->Success();
    });
  }
  ~WebLogin() {
    channel_.SetMethodCallHandler(nullptr);
    if (window_) window_->Silence();
  }

 private:
  Channel channel_;
  std::shared_ptr<LoginWindow> window_;
};

std::shared_ptr<WebLogin> RegisterWebLogin(flutter::BinaryMessenger* messenger) {
  return std::make_shared<WebLogin>(messenger);
}
