import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nodeloc_app/api/discourse_api.dart';
import 'package:nodeloc_app/app_state.dart';
import 'package:nodeloc_app/screens/topic_detail_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 话题 3 共 3 楼：一楼（楼主）+ 两条回复，其中一条是子回复。
/// 话题详情改为 Nekogram 线程后，详情页只取一楼，回复由 thread 接口提供。
class _FakeTopic implements HttpClientAdapter {
  final List<String> requests = [];

  Map<String, dynamic> _post(int n, {int? replyTo}) => {
        'id': 100 + n,
        'post_number': n,
        'author': 'user$n',
        'author_id': n,
        'author_title': n == 2 ? '认证商家' : null,
        'author_group': n == 3 ? {'name': 'gold', 'label': '黄金会员', 'color': 'b7791f'} : null,
        'html': '<p>第 $n 楼</p>',
        if (replyTo != null) 'reply_to_post_number': replyTo,
      };

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final uri = options.uri;
    requests.add('${uri.path}?${uri.query}');
    Object body;
    var status = 200;
    if (uri.path == '/api/v1/topics/3') {
      body = {
        'topic': {'id': 3, 'title': '线程话题', 'reply_count': 2},
        'posts': [_post(1)],
        'next_after': null,
        'permissions': {'reply': true},
      };
    } else if (uri.path == '/api/v1/topics/3/thread') {
      // 楼层 2 是根回复，楼层 3 是它的子回复（depth 2）。
      body = {
        'posts': [
          {..._post(2), 'depth': 1, 'replies': 1},
          {..._post(3, replyTo: 2), 'depth': 2, 'replies': 0},
        ],
        'next_offset': null,
      };
    } else if (uri.path == '/api/v1/nodes') {
      body = {'nodes': []};
    } else if (uri.path == '/api/v1/topics/3/red-envelope') {
      status = 404;
      body = {'error': {'code': 'not_found', 'message': '不存在'}};
    } else {
      status = 404;
      body = {'error': {'code': 'not_found', 'message': '不存在'}};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('话题详情：一楼 + 线程式回复，子回复带层级与作者徽章', (tester) async {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final fake = _FakeTopic();
    final dio = Dio(BaseOptions(
      baseUrl: 'https://example.test',
      validateStatus: (s) => s != null,
      responseType: ResponseType.plain,
    ))..httpClientAdapter = fake;
    final app = AppState.withApi(prefs, DiscourseApi(base: 'https://example.test', dio: dio));

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: const MaterialApp(home: TopicDetailScreen(topicId: 3)),
    ));
    await tester.pumpAndSettle();

    // 一楼与两条回复都在，且只出现一次。
    expect(find.textContaining('第 1 楼', findRichText: true), findsOneWidget);
    expect(find.textContaining('第 2 楼', findRichText: true), findsOneWidget);
    expect(find.textContaining('第 3 楼', findRichText: true), findsOneWidget);

    // 徽章来自站点字段，而不是编造。
    expect(find.text('楼主'), findsOneWidget);
    expect(find.text('黄金会员'), findsOneWidget);
    expect(find.text('认证商家'), findsOneWidget);

    // 回复数不含一楼（话题共 3 楼，即 2 条回复）。
    expect(find.text('2 回复'), findsOneWidget);

    // 详情页不再有楼层分页/缺口补全按钮。
    expect(find.textContaining('加载中间楼层'), findsNothing);
    expect(find.textContaining('加载更多（已显示'), findsNothing);
    expect(fake.requests.where((r) => r.startsWith('/api/v1/topics/3/thread')), hasLength(1));
  });
}
