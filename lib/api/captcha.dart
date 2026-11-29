/// 站点的人机验证（`GET /api/v1/auth/captcha`）。
///
/// 登录、注册、注册验证码、找回密码这四个未登录的写操作可能需要验证码 token。
/// token 只能由验证码提供方自己的网页组件生成，所以网络层通过 [CaptchaSolver]
/// 把“请用户完成验证”交给界面层（见 lib/oauth/captcha_dialog.dart），自己只负责发送。
library;

class CaptchaConfig {
  final bool enabled;

  /// `hcaptcha`、`turnstile` 或 `recaptcha`。
  final String provider;
  final String siteKey;

  /// 提供方脚本地址；hCaptcha 的地址已带 `render=explicit` 和 onload 回调名。
  final String script;
  final Map<String, bool> actions;

  /// `always` 每次登录都要；`after_failures` 失败几次后服务端才要求。
  final String loginMode;

  const CaptchaConfig({
    this.enabled = false,
    this.provider = '',
    this.siteKey = '',
    this.script = '',
    this.actions = const {},
    this.loginMode = 'always',
  });

  factory CaptchaConfig.fromJson(Map json) => CaptchaConfig(
        enabled: json['enabled'] == true,
        provider: json['provider']?.toString() ?? '',
        siteKey: json['site_key']?.toString() ?? '',
        script: json['script']?.toString() ?? '',
        actions: {
          for (final e in ((json['actions'] as Map?) ?? const {}).entries)
            e.key.toString(): e.value == true,
        },
        loginMode: json['login_mode']?.toString() ?? 'always',
      );

  /// 这个操作当前是否需要验证码。
  bool guards(String action) => enabled && siteKey.isNotEmpty && actions[action] == true;

  /// 登录是否要在第一次尝试前就先完成验证。
  bool get loginUpfront => loginMode != 'after_failures';
}

/// 让用户完成一次验证，返回 token。用户关闭验证窗口时返回空字符串；
/// 当前平台显示不了验证组件时返回 null（桌面端即打不开网页窗口，浏览器登录同样用不了）。
typedef CaptchaSolver = Future<String?> Function(CaptchaConfig config, String action);

/// 验证码相关的操作名，与服务端 `actions` 的键一致。
abstract final class CaptchaAction {
  static const login = 'login';
  static const register = 'register';
  static const registerCode = 'register_code';
  static const passwordReset = 'password_reset';
}

/// 生成验证组件页面。三家提供方都支持 `render(container, options)` 的显式渲染。
/// [channel] 是页面回传 token 用的 JavaScript 通道名。
String captchaPage(CaptchaConfig config, {String channel = 'NekolocCaptcha', String lang = 'zh-CN'}) {
  final global = switch (config.provider) {
    'turnstile' => 'turnstile',
    'recaptcha' => 'grecaptcha',
    _ => 'hcaptcha',
  };
  var src = config.script.isNotEmpty
      ? config.script
      : switch (config.provider) {
          'turnstile' => 'https://challenges.cloudflare.com/turnstile/v0/api.js',
          'recaptcha' => 'https://www.google.com/recaptcha/api.js',
          _ => 'https://js.hcaptcha.com/1/api.js',
        };
  // 服务端给的 hCaptcha 地址已带 onload=nlCaptchaLoaded；其他提供方要补上显式渲染参数。
  if (!src.contains('onload=')) src += '${src.contains('?') ? '&' : '?'}onload=nlCaptchaLoaded';
  if (!src.contains('render=')) src += '&render=explicit';
  if (config.provider != 'turnstile') src += '&hl=$lang';
  final key = config.siteKey.replaceAll('"', '');
  return '''
<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body{margin:0;background:transparent}#c{display:flex;justify-content:center;padding-top:8px}</style>
</head><body><div id="c"></div>
<script>
function send(kind, value){ try { $channel.postMessage(kind + ':' + value); } catch (e) {} }
function nlCaptchaLoaded(){
  try {
    window.$global.render('c', {
      sitekey: "$key",
      callback: function(t){ send('token', t); },
      'error-callback': function(e){ send('error', String(e || 'error')); },
      'expired-callback': function(){ send('error', 'expired'); }
    });
    send('ready', '1');
  } catch (e) { send('error', String(e)); }
}
</script>
<script src="${src.replaceAll('"', '')}" async defer></script>
</body></html>''';
}

/// 桌面端（Windows、macOS、Linux）的验证页面。
///
/// 桌面上没有可以嵌进对话框的 WebView，改在独立窗口里打开站点自己的一个页面
/// （[captchaHostUrl]），再用窗口的“文档创建时执行脚本”接口注入验证组件：
/// 这样页面来源是站点域名，hCaptcha 的站点密钥才认；站点的 CSP 不允许内联脚本，
/// 但宿主注入的脚本不受页面 CSP 限制，组件脚本本身来自 *.hcaptcha.com，CSP 允许。
/// 拿到 token 后跳转到 [captchaCallbackScheme]，由窗口拦截。
const captchaCallbackScheme = 'nekoloc-captcha://';

String captchaHostUrl(String base) => '${base.replaceAll(RegExp(r'/+$'), '')}/robots.txt';

/// 注入到宿主页面的脚本（文档创建时执行，等 DOM 就绪后接管页面）。
String captchaInjection(CaptchaConfig config, {String lang = 'zh-CN', String hostPath = '/robots.txt'}) {
  final global = switch (config.provider) {
    'turnstile' => 'turnstile',
    'recaptcha' => 'grecaptcha',
    _ => 'hcaptcha',
  };
  var src = config.script.isNotEmpty
      ? config.script
      : switch (config.provider) {
          'turnstile' => 'https://challenges.cloudflare.com/turnstile/v0/api.js',
          'recaptcha' => 'https://www.google.com/recaptcha/api.js',
          _ => 'https://js.hcaptcha.com/1/api.js',
        };
  if (!src.contains('onload=')) src += '${src.contains('?') ? '&' : '?'}onload=nlCaptchaLoaded';
  if (!src.contains('render=')) src += '&render=explicit';
  if (config.provider != 'turnstile') src += '&hl=$lang';
  // 只允许出现在 JS 字符串里的安全字符，防止配置内容跳出字符串。
  String js(String v) => v.replaceAll(RegExp(r'''[^A-Za-z0-9_\-.:/?&=%~+]'''), '');
  final key = js(config.siteKey);
  final script = js(src);
  return '''
(function(){
  // 窗口的“文档创建时执行”脚本对所有框架都生效，包括 hCaptcha 自己的 iframe。
  // 只接管顶层的宿主页面，否则会把验证组件的 iframe 也清空，组件就加载失败了。
  try { if (window.top !== window) return; } catch (e) { return; }
  if (location.pathname !== "$hostPath") return;
  if (window.__nlCaptcha) return; window.__nlCaptcha = true;
  function go(kind, v){ location.href = "$captchaCallbackScheme" + kind + "?v=" + encodeURIComponent(v || ""); }
  function note(t){ var n = document.getElementById("nl-note"); if (n) n.textContent = t; }
  window.nlCaptchaLoaded = function(){
    try {
      window.$global.render("nl-c", {
        sitekey: "$key",
        callback: function(t){ go("token", t); },
        "error-callback": function(e){ note("验证组件出错（" + (e || "error") + "），请关闭窗口后重试，或改用浏览器登录。"); },
        "expired-callback": function(){ note("验证已过期，请重新完成。"); }
      });
      note("请完成人机验证，完成后窗口会自动关闭。");
    } catch (e) { note("验证组件加载失败：" + e); }
  };
  function mount(){
    var d = document;
    d.documentElement.innerHTML = "<head><meta name=viewport content='width=device-width,initial-scale=1'></head>" +
      "<body style='margin:0;font-family:system-ui,sans-serif;background:#fff;color:#222'>" +
      "<p id=nl-note style='margin:16px;font-size:14px'>正在加载人机验证…</p>" +
      "<div id=nl-c style='display:flex;justify-content:center'></div></body>";
    var s = d.createElement("script");
    s.src = "$script"; s.async = true;
    s.onerror = function(){ note("验证组件加载失败，请检查网络后重试，或改用浏览器登录。"); };
    d.head.appendChild(s);
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", mount); else mount();
})();''';
}

/// 解析窗口拦截到的回调地址；不是验证回调时返回 null。
({String kind, String value})? parseCaptchaCallback(String url) {
  if (!url.startsWith(captchaCallbackScheme)) return null;
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  return (kind: uri.host, value: uri.queryParameters['v'] ?? '');
}
