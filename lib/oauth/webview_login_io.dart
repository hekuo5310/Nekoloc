import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../update_checker.dart';
import 'desktop_callback_window.dart';

/// 移动端：应用内全屏 WebView 路由
class _WebViewLoginPage extends StatefulWidget {
  final String url;
  final String callbackScheme;
  const _WebViewLoginPage({required this.url, required this.callbackScheme});

  @override
  State<_WebViewLoginPage> createState() => _WebViewLoginPageState();
}

class _WebViewLoginPageState extends State<_WebViewLoginPage> {
  late final WebViewController _controller;
  bool _done = false;

  void _maybeFinish(String url) {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop(url);
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          if (request.url.startsWith(widget.callbackScheme)) {
            _maybeFinish(request.url);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录 NodeLoc', style: TextStyle(fontSize: 16)),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}

Future<String?> openAuthorizeWindow(BuildContext context, String authUrl,
    {String callbackScheme = 'nodeloc://'}) async {
  // ---------------------------------------------------------------- 桌面端
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    return openDesktopCallbackWindow(
      url: authUrl,
      callbackScheme: callbackScheme,
      title: 'Nekoloc 登录',
      userAgentApp: 'Nekoloc/$kAppVersion',
    );
  }

  // ---------------------------------------------------------------- 移动端
  if (Platform.isAndroid || Platform.isIOS) {
    if (!context.mounted) return null;
    return Navigator.of(context, rootNavigator: true).push<String?>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _WebViewLoginPage(url: authUrl, callbackScheme: callbackScheme),
      ),
    );
  }

  return null;
}
