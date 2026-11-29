import 'package:flutter_test/flutter_test.dart';
import 'package:nodeloc_app/api/captcha.dart';

void main() {
  const config = CaptchaConfig(
    enabled: true,
    provider: 'hcaptcha',
    siteKey: 'd2a8ddf6-4c2a-4054-ac7c-2e288c2477aa',
    script: 'https://js.hcaptcha.com/1/api.js?render=explicit&onload=nlCaptchaLoaded',
    actions: {'login': true},
  );

  test('桌面端注入脚本：用站点密钥渲染，脚本来自 hcaptcha，token 走回调地址', () {
    final js = captchaInjection(config);
    expect(js, contains('sitekey: "d2a8ddf6-4c2a-4054-ac7c-2e288c2477aa"'));
    expect(js, contains('s.src = "https://js.hcaptcha.com/1/api.js?render=explicit&onload=nlCaptchaLoaded&hl=zh-CN"'));
    expect(js, contains('"$captchaCallbackScheme"'));
    expect(captchaHostUrl('https://www.nodeloc.com/'), 'https://www.nodeloc.com/robots.txt');
    // 只接管顶层宿主页面，不能进入 hCaptcha 自己的 iframe。
    expect(js, contains('window.top !== window'));
    expect(js, contains('location.pathname !== "/robots.txt"'));
  });

  test('配置里的引号等字符不能跳出脚本字符串', () {
    final js = captchaInjection(const CaptchaConfig(
      enabled: true,
      siteKey: 'abc";alert(1);//',
      script: 'https://js.hcaptcha.com/1/api.js"><script>',
    ));
    expect(js, contains('sitekey: "abcalert1//"'));
    expect(js, isNot(contains('alert(1)')));
    expect(js, isNot(contains('<script>')));
  });

  test('回调地址解析：token 解码，其他地址忽略', () {
    final cb = parseCaptchaCallback('nekoloc-captcha://token?v=P1_abc%2Bdef');
    expect(cb!.kind, 'token');
    expect(cb.value, 'P1_abc+def');
    expect(parseCaptchaCallback('https://www.nodeloc.com/robots.txt'), isNull);
  });
}
