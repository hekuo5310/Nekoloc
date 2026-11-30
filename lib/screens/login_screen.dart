import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/discourse_api.dart';
import '../app_state.dart';
import 'password_reset_screen.dart';
import 'signup_screen.dart';
import '../api/friendly_error.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _loginCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  final _totpCtrl = TextEditingController();
  bool _obscure = true;
  bool _showTotp = false;
  bool _busy = false;
  String? _error;
  /// 人机验证没完成：在错误提示下给出“改用浏览器登录”。
  bool _offerBrowser = false;

  @override
  void dispose() {
    _loginCtrl.dispose();
    _pwdCtrl.dispose();
    _totpCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final login = _loginCtrl.text.trim();
    final pwd = _pwdCtrl.text;
    if (login.isEmpty || pwd.isEmpty) {
      setState(() => _error = '请输入用户名 / 邮箱和密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _offerBrowser = false;
    });
    final app = context.read<AppState>();
    try {
      await app.login(login, pwd, _showTotp ? _totpCtrl.text : null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('欢迎回来，${app.user?.username ?? ''}')),
        );
      }
    } on CaptchaUnavailableException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // 打不开验证窗口时浏览器登录用的是同一个网页组件，同样打不开，就不再提供。
        _offerBrowser = e.cancelled;
        _error = e.cancelled ? '已取消人机验证。也可以改用浏览器登录，在站点页面里完成验证。' : e.message;
      });
    } on SecondFactorRequiredException catch (e) {
      setState(() {
        _busy = false;
        _showTotp = true;
        _error = '${e.message}\n已为你展开动态口令（2FA）输入框';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = friendlyError(e);
      });
    }
  }

  /// 浏览器登录：在站点登录页完成（第三方账号、两步验证、人机验证都在页面里），完成后自动返回
  Future<void> _browserLogin() async {
    final app = context.read<AppState>();
    setState(() {
      _busy = true;
      _error = null;
      _offerBrowser = false;
    });
    try {
      await app.loginViaBrowser(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('欢迎回来，${app.user?.username ?? ''}')),
        );
      }
    } catch (e) {
      final cancelled = e.toString() == '已取消授权';
      if (!cancelled && mounted) {
        setState(() => _error = '浏览器登录失败：${friendlyError(e, fallback: '请稍后重试')}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final siteTitle = app.siteInfo?.title ?? 'NodeLoc';
    final siteDesc =
        app.siteInfo?.description ?? '自由、平等、友好、开放、有趣的互联网交流社区';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 20),
                  Center(
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withOpacity(0.6),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Image.asset('assets/icon/app_icon.png',
                            width: 68, height: 68),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Center(
                    child: Text(siteTitle,
                        style: const TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      siteDesc,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(height: 26),
                  TextField(
                    controller: _loginCtrl,
                    autofillHints: const [AutofillHints.username],
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '用户名或邮箱',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pwdCtrl,
                    obscureText: _obscure,
                    onSubmitted: (_) => _busy ? null : _submit(),
                    decoration: InputDecoration(
                      hintText: '密码',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(_obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: _showTotp
                        ? Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: TextField(
                              controller: _totpCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                hintText: '动态口令（2FA 验证码）',
                                prefixIcon: Icon(Icons.password_outlined),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _showTotp = !_showTotp),
                      icon: const Icon(Icons.vpn_key_outlined, size: 16),
                      label: Text(
                        _showTotp ? '收起 2FA' : '使用动态口令（2FA）',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style:
                            TextStyle(fontSize: 13, color: scheme.onErrorContainer),
                      ),
                    ),
                    if (_offerBrowser)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: _busy ? null : _browserLogin,
                          icon: const Icon(Icons.open_in_browser, size: 18),
                          label: const Text('改用浏览器登录'),
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  const SizedBox(height: 4),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.2, color: Colors.white))
                          : const Text('登录',
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) => const SignupScreen())),
                        child: const Text('注册新账号'),
                      ),
                      Text('·',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                      TextButton(
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) => const PasswordResetScreen())),
                        child: const Text('忘记密码'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Divider(
                            color: scheme.outlineVariant.withOpacity(0.5)),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('或',
                            style: TextStyle(
                                fontSize: 12, color: scheme.onSurfaceVariant)),
                      ),
                      Expanded(
                        child: Divider(
                            color: scheme.outlineVariant.withOpacity(0.5)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _browserLogin,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: scheme.primary,
                        side: BorderSide(color: scheme.primary.withOpacity(0.45)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(Icons.open_in_browser, size: 19),
                      label: const Text('浏览器登录'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '在站点登录页完成登录，支持 GitHub、X 等第三方账号、\n'
                    '两步验证和人机验证，完成后自动返回本应用。\n'
                    'Google 不允许在应用内页面登录，请改用其他方式',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant.withOpacity(0.85),
                        height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    alignment: Alignment.center,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: scheme.secondary.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Nekoloc 为社区第三方开源客户端，与 NodeLoc 官方无关',
                      style: TextStyle(
                          fontSize: 11, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
