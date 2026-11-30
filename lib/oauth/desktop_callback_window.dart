import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart';

/// 桌面端（Windows、macOS、Linux）的独立网页窗口：打开 [url]，等页面跳转到
/// [callbackScheme] 开头的地址后关闭窗口，把这个地址返回。
///
/// 用户关掉窗口时返回 null。窗口建不起来（例如 Windows 缺少 WebView2 运行时）时
/// 抛出异常，由调用方决定怎么提示。[script] 会在每个文档（含子框架）创建时执行。
Future<String?> openDesktopCallbackWindow({
  required String url,
  required String callbackScheme,
  required String title,
  int width = 500,
  int height = 720,
  String? userAgentApp,
  String? script,
}) async {
  final webview = await WebviewWindow.create(
    configuration: CreateConfiguration(
      windowWidth: width,
      windowHeight: height,
      title: title,
      titleBarHeight: 40,
    ),
  );
  if (userAgentApp != null) webview.setApplicationNameForUserAgent(userAgentApp);
  if (script != null) webview.addScriptToExecuteOnDocumentCreated(script);

  final done = Completer<String?>();
  // desktop_webview_window 0.3 起：返回 true 表示放行，false 表示拦截。
  // （以前的版本含义相反，按旧写法会把所有页面都拦掉，窗口一直白屏。）
  webview.setOnUrlRequestCallback((requested) {
    if (!requested.startsWith(callbackScheme)) return true;
    if (!done.isCompleted) done.complete(requested);
    return false; // 回调地址不真正跳转
  });
  unawaited(webview.onClose.then((_) {
    if (!done.isCompleted) done.complete(null);
  }));
  webview.launch(url);

  final result = await done.future;
  try {
    webview.close();
  } catch (_) {}
  return result;
}
