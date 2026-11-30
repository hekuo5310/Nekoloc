import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/discourse_api.dart';
import '../api/friendly_error.dart';
import '../app_state.dart';
import '../blocked_users.dart';
import '../models.dart';
import '../plugin_actions.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import '../widgets/plugin_strip.dart';
import '../widgets/post_actions.dart';
import '../widgets/post_body.dart';
import '../widgets/poll_card.dart';
import 'composer_screen.dart';
import 'nested_topic_screen.dart';
import 'public_profile_screen.dart';
import 'tag_topics_screen.dart';

/// 话题详情：话题头（标题 / 标签 / 统计）+ 线程式回复（图中的评论布局）。
/// 楼层分页与嵌套开关已取消，回复始终按 Nekogram 的线程层级展示。
class TopicDetailScreen extends StatefulWidget {
  final int topicId;
  final int? initialPostId;
  final int? initialPostNumber;
  const TopicDetailScreen({super.key, required this.topicId, this.initialPostId,
    this.initialPostNumber});

  @override
  State<TopicDetailScreen> createState() => _TopicDetailScreenState();
}

class _TopicDetailScreenState extends State<TopicDetailScreen> {
  TopicDetail? _detail;
  String? _error;
  bool _loading = true;
  bool _bookmarkBusy = false;
  bool _notificationBusy = false;
  DateTime _openedAt = DateTime.now();
  DiscourseApi? _apiRef;
  /// 线程里实际加载出来的楼层号（含后续页与展开的子回复），用于阅读进度上报。
  final Set<int> _threadPostNumbers = {};
  /// 一楼投票请求进行中。
  bool _firstVoting = false;
  /// 一楼投票自己的忙碌标记："postId:pollName"。
  final Set<String> _pollBusy = {};

  @override
  void initState() {
    super.initState();
    _openedAt = DateTime.now();
    _apiRef = context.read<AppState>().api;
    _load();
  }

  @override
  void dispose() {
    _reportTimings();
    super.dispose();
  }

  /// 上报阅读进度（同步已读/未读状态）
  void _reportTimings() {
    final d = _detail;
    final api = _apiRef;
    if (d == null || api == null || d.posts.isEmpty) return;
    final totalMs = DateTime.now().difference(_openedAt).inMilliseconds;
    if (totalMs < 2000) return;
    // 楼层号：首页楼层 + 线程里实际加载出来的回复。
    final numbers = <int>{
      for (final p in d.posts) p.postNumber,
      ..._threadPostNumbers,
    }.toList()
      ..sort();
    if (numbers.isEmpty) return;
    final per = (totalMs / numbers.length).round().clamp(1000, 60000);
    final timings = <int, int>{};
    for (final number in numbers) {
      timings[number] = per;
    }
    api.postTimings(d.id, totalMs.clamp(0, 3600000), timings);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = context.read<AppState>().api;
      final blockedNow = context.read<AppState>().blockedUsernames;
      var d = await api.topic(widget.topicId, postNumber: widget.initialPostNumber);
      d = _copyWithPosts(d, visiblePosts(d.posts, blockedNow));
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  TopicDetail _copyWithPosts(TopicDetail d, List<Post> posts) => TopicDetail(
        id: d.id,
        title: d.title,
        slug: d.slug,
        postsCount: d.postsCount,
        categoryId: d.categoryId,
        views: d.views,
        likeCount: d.likeCount,
        closed: d.closed,
        archived: d.archived,
        notificationLevel: d.notificationLevel,
        createdAt: d.createdAt,
        posts: posts,
        stream: d.stream,
        tags: d.tags,
        redEnvelope: d.redEnvelope,
        nextAfter: d.nextAfter,
        canReply: d.canReply,
        gapAfter: d.gapAfter,
        gapBefore: d.gapBefore,
      );

  void _hint(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _toggleBookmark() async {
    final d = _detail;
    if (d == null || d.posts.isEmpty) return;
    if (!context.read<AppState>().isLoggedIn) {
      _hint('请先登录');
      return;
    }
    if (_bookmarkBusy) return;
    setState(() => _bookmarkBusy = true);
    final actions = PostActions(context, topicId: d.id, slug: d.slug);
    final updated = await actions.toggleBookmark(d.posts.first, d.id);
    if (!mounted) return;
    if (updated != null) {
      final latest = _detail;
      if (latest != null) {
        final posts = latest.posts.map((p) => p.id != updated.id ? p : updated).toList();
        setState(() => _detail = _copyWithPosts(latest, posts));
      }
    }
    setState(() => _bookmarkBusy = false);
  }

  Future<void> _firstPostAction(String action, Post post) async {
    final d = _detail;
    if (d == null) return;
    final actions = PostActions(context, topicId: d.id, slug: d.slug);
    if (action == 'copy') {
      actions.copyLink(post.postNumber);
    } else if (action == 'bookmark') {
      await _toggleBookmark();
    } else if (action == 'source') {
      await actions.showSource(post);
    } else if (action == 'report') {
      await actions.report(post);
    } else if (action == 'edit') {
      if (await actions.edit(post) && mounted) _load();
    } else if (action == 'delete') {
      final result = await actions.delete(post);
      if (!mounted || result == null) return;
      // 一楼被删除意味着整个话题没了，直接退出；否则刷新话题。
      if (result) {
        Navigator.pop(context);
      } else {
        _load();
      }
    }
  }

  /// 一楼投票：与线程里的回复共用同一套赞成 / 反对接口。
  Future<void> _voteFirst(Post post, String direction) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      _hint('请先登录');
      return;
    }
    // 请求返回前把两个按钮都锁住，避免用同一份旧状态并发提交。
    if (_firstVoting) return;
    setState(() => _firstVoting = true);
    try {
      final target = post.voteDirection == direction ? 'none' : direction;
      final result = await app.api.castPostVote(post.id, target);
      if (!mounted) return;
      final d = _detail;
      if (d == null) return;
      final posts = d.posts.map((p) => p.id != post.id ? p : p.copyWith(
        likeCount: toInt(result['like_count']) ?? p.likeCount,
        likedByMe: result.containsKey('acted') ? result['acted'] == true : p.likedByMe,
        voteScore: toInt(result['vote_score']) ?? p.voteScore,
        voteDirection: result['vote_direction']?.toString() ?? target,
        canVoteDown: result.containsKey('can_vote_down')
            ? result['can_vote_down'] == true : p.canVoteDown,
      )).toList();
      setState(() => _detail = _copyWithPosts(d, posts));
    } catch (e) {
      _hint('投票失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _firstVoting = false);
    }
  }

  /// 参与抽奖：服务端返回最新的抽奖状态，只替换这一楼。
  Future<void> _joinLottery(Post post) async {
    final lottery = post.lottery;
    if (lottery == null) return;
    final d = _detail;
    if (d == null) return;
    final next = await showLotteryDialog(context, context.read<AppState>().api, lottery,
        postId: post.id);
    if (next == null || !mounted) return;
    final latest = _detail;
    if (latest == null) return;
    final idx = latest.posts.indexWhere((p) => p.id == post.id);
    if (idx < 0) return;
    final posts = [...latest.posts];
    posts[idx] = posts[idx].copyWith(lottery: next);
    setState(() => _detail = _copyWithPosts(latest, posts));
    _hint('已参与抽奖');
  }

  Future<void> _reply({int? replyToPostNumber, String? hint}) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      _hint('请先登录');
      return;
    }
    if (_detail?.closed == true || _detail?.archived == true) {
      _hint('该话题已关闭，无法回复');
      return;
    }
    final ok = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ComposerScreen(
          isNewTopic: false,
          topicId: widget.topicId,
          replyToPostNumber: replyToPostNumber,
          hint: hint,
        ),
      ),
    );
    if (ok == true && mounted) {
      _load();
    }
  }

  Future<void> _openInBrowser() async {
    final d = _detail;
    if (d == null) return;
    final url = '${AppState.baseUrl}/t/${d.slug ?? 'topic'}/${d.id}';
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _changeNotificationLevel(int level) async {
    if (_notificationBusy) return;
    setState(() => _notificationBusy = true);
    try {
      await context.read<AppState>().api.setTopicNotificationLevel(widget.topicId, level);
      if (!mounted) return;
      await _load();
      _hint('通知设置已更新');
    } catch (e) {
      _hint('通知设置失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _pollVote(Post post, PostPoll poll, List<String>? options) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) { _hint('请先登录'); return; }
    if (!poll.canVote) return;
    if (options != null && !poll.validSelection(options.toSet())) {
      _hint('请选择 ${poll.minimum}–${poll.maximum} 项'); return;
    }
    final key = '${post.id}:${poll.name}';
    if (_pollBusy.contains(key)) return;
    setState(() => _pollBusy.add(key));
    try {
      final result = options == null
          ? await app.api.removePollVote(post.id, poll.name)
          : await app.api.votePoll(post.id, poll.name, options);
      if (!mounted) return;
      if (result.poll == null || result.vote == null) {
        await _load();
        return;
      }
      final d = _detail;
      if (d == null) return;
      final posts = d.posts.map((p) => p.id != post.id ? p : p.copyWith(
        polls: p.polls.map((item) => item.name == poll.name ? result.poll! : item).toList(),
        pollsVotes: {...p.pollsVotes, poll.name: result.vote!},
      )).toList();
      setState(() => _detail = _copyWithPosts(d, posts));
    } catch (e) {
      _hint('投票操作失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _pollBusy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final scheme = Theme.of(context).colorScheme;
    final first = d?.posts.isNotEmpty == true ? d!.posts.first : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          d?.title.replaceAll(RegExp(r'<[^>]*>'), '') ?? '话题',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16.5),
        ),
        actions: [
          if (first != null)
            IconButton(
              tooltip: first.bookmarked ? '取消收藏' : '收藏话题',
              onPressed: _bookmarkBusy ? null : _toggleBookmark,
              icon: _bookmarkBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      first.bookmarked ? Icons.bookmark : Icons.bookmark_border,
                      color: first.bookmarked ? scheme.secondary : null,
                    ),
            ),
          IconButton(
            tooltip: '在浏览器中打开',
            icon: const Icon(Icons.open_in_new),
            onPressed: d == null ? null : _openInBrowser,
          ),
          if (d != null && context.watch<AppState>().isLoggedIn)
            PopupMenuButton<int>(
              tooltip: '话题通知',
              enabled: !_notificationBusy,
              icon: const Icon(Icons.notifications_outlined),
              onSelected: _changeNotificationLevel,
              itemBuilder: (_) => [
                for (final (level, label) in [
                  (3, '关注：每条回复都通知'),
                  (2, '追踪：显示未读回复'),
                  (1, '普通：仅提及时通知'),
                  (0, '静音：不提醒'),
                ])
                  PopupMenuItem(
                    value: level,
                    child: Row(children: [
                      if (d.notificationLevel == level) const Icon(Icons.check, size: 18),
                      if (d.notificationLevel == level) const SizedBox(width: 6),
                      Text(label),
                    ]),
                  ),
              ],
            ),
        ],
      ),
      // 未登录时仍显示回复按钮（点击提示登录）；已登录但无权回复时才隐藏。
      floatingActionButton: d == null || d.closed || d.archived ||
              (context.read<AppState>().isLoggedIn && !d.canReply)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _reply(),
              icon: const Icon(Icons.reply),
              label: const Text('回复'),
            ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : d == null
                  ? const EmptyView(text: '内容不存在')
                  : NestedTopicView(
                      topicId: d.id,
                      slug: d.slug,
                      // 一楼由头部固定展示，线程里只需定位其余楼层。
                      focusPostId: widget.initialPostId == first?.id
                          ? null
                          : widget.initialPostId,
                      canReply: !d.closed && !d.archived && d.canReply,
                      onPostNumbers: (numbers) {
                        _threadPostNumbers
                          ..clear()
                          ..addAll(numbers);
                      },
                      // 话题头、红包与一楼作为线程列表的头部一起滚动，
                      // 一楼很长时也能完整看到，不会把它裁在固定区域里。
                      header: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                            child: _TopicHeader(detail: d),
                          ),
                          if (d.redEnvelope != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                              child:
                                  TopicRedEnvelopeBanner(envelope: d.redEnvelope!),
                            ),
                          if (first != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
                              child: _FirstPost(
                                post: first,
                                detail: d,
                                onReply: () =>
                                    _reply(replyToPostNumber: first.postNumber,
                                        hint:
                                            '回复 #${first.postNumber} ${first.username}'),
                                onPollVote: (poll, options) =>
                                    _pollVote(first, poll, options),
                                onMenu: (action) => _firstPostAction(action, first),
                                onVote: (direction) => _voteFirst(first, direction),
                                voting: _firstVoting,
                                pollBusy: _pollBusy,
                                onLottery: first.lottery?.isOpen == true &&
                                        context.read<AppState>().isLoggedIn
                                    ? () => _joinLottery(first)
                                    : null,
                              ),
                            ),
                        ],
                      ),
                    ),
    );
  }
}

/// 话题头：标题、标签、统计（浏览 / 回复数 / 赞）。
class _TopicHeader extends StatelessWidget {
  final TopicDetail detail;
  const _TopicHeader({required this.detail});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            detail.title.replaceAll(RegExp(r'<[^>]*>'), ''),
            style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, height: 1.4),
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(Icons.visibility, size: 13, color: muted),
              const SizedBox(width: 3),
              Text(compactNumber(detail.views),
                  style: TextStyle(fontSize: 12, color: muted)),
              const SizedBox(width: 12),
              Icon(Icons.chat_bubble_outline, size: 13, color: muted),
              const SizedBox(width: 3),
              Text('${detail.postsCount - 1 > 0 ? detail.postsCount - 1 : 0} 回复',
                  style: TextStyle(fontSize: 12, color: muted)),
              const SizedBox(width: 12),
              Icon(Icons.favorite_outline, size: 13, color: muted),
              const SizedBox(width: 3),
              Text(compactNumber(detail.likeCount),
                  style: TextStyle(fontSize: 12, color: muted)),
              const Spacer(),
              Text(timeAgo(detail.createdAt),
                  style: TextStyle(fontSize: 12, color: muted)),
            ],
          ),
        ),
        if (detail.tags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final tag in detail.tags)
                ActionChip(
                  label: Text('#$tag'),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => TagTopicsScreen(tag: tag),
                  )),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 一楼（楼主）：作者 + 正文 + 插件信息 + 投票 + 回复。
class _FirstPost extends StatelessWidget {
  final Post post;
  final TopicDetail detail;
  final VoidCallback onReply;
  final void Function(PostPoll poll, List<String>? options) onPollVote;
  final ValueChanged<String> onMenu;
  final ValueChanged<String> onVote;
  final bool voting;
  final Set<String> pollBusy;
  final VoidCallback? onLottery;

  const _FirstPost({
    required this.post,
    required this.detail,
    required this.onReply,
    required this.onPollVote,
    required this.onMenu,
    required this.onVote,
    required this.voting,
    required this.pollBusy,
    this.onLottery,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => PublicProfileScreen(username: post.username))),
              child: UserAvatar(
                avatarTemplate: post.avatarTemplate,
                username: post.username,
                size: 34,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: () => Navigator.push(context,
                            MaterialPageRoute(
                                builder: (_) => PublicProfileScreen(username: post.username))),
                        child: Text(
                          post.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                    AuthorBadge(post: post),
                    Container(
                      margin: const EdgeInsets.only(left: 5),
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: NL.orangeDark.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text('楼主',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: scheme.secondary,
                          )),
                    ),
                  ]),
                  Text(
                    timeAgo(post.createdAt),
                    style: TextStyle(fontSize: 10.5, color: muted),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: onReply,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: Icon(Icons.reply, size: 16, color: muted),
              label: Text('回复', style: TextStyle(fontSize: 12.5, color: muted)),
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              tooltip: '更多',
              onSelected: onMenu,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'copy', child: Text('复制楼层链接')),
                PopupMenuItem(
                  value: 'bookmark',
                  child: Text(post.bookmarked ? '取消收藏此楼层' : '收藏此楼层'),
                ),
                if (post.canEdit)
                  const PopupMenuItem(value: 'edit', child: Text('编辑帖子')),
                if (post.canDelete)
                  const PopupMenuItem(value: 'delete', child: Text('删除帖子')),
                const PopupMenuItem(value: 'source', child: Text('查看源码')),
                const PopupMenuItem(value: 'report', child: Text('举报帖子')),
              ],
              icon: Icon(Icons.more_vert, size: 18, color: muted),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 43),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PostBody(
                post: post,
                topicId: detail.id,
                onOpenTopic: (id) => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => TopicDetailScreen(topicId: id)),
                ),
              ),
              PostPluginStrip(
                post: post,
                onReward: null,
                onLottery: onLottery,
              ),
              if (post.voteScore != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    InkWell(
                      onTap: voting ? null : () => onVote('up'),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            post.voteDirection == 'up'
                                ? Icons.arrow_circle_up
                                : Icons.arrow_circle_up_outlined,
                            size: 17,
                            color: post.voteDirection == 'up' ? scheme.primary : muted,
                          ),
                          if ((post.voteScore ?? 0) > 0) ...[
                            const SizedBox(width: 4),
                            Text('${post.voteScore}',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: post.voteDirection == 'up'
                                        ? scheme.primary
                                        : muted)),
                          ],
                        ]),
                      ),
                    ),
                    InkWell(
                      onTap: !post.canVoteDown && post.voteDirection != 'down'
                          ? null
                          : (voting ? null : () => onVote('down')),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Icon(
                          post.voteDirection == 'down'
                              ? Icons.arrow_circle_down
                              : Icons.arrow_circle_down_outlined,
                          size: 17,
                          color: post.voteDirection == 'down' ? scheme.error : muted,
                        ),
                      ),
                    ),
                  ]),
                ),
              if (!post.hidden)
                for (final poll in post.polls)
                  PollCard(
                    key: ValueKey('${post.id}:${poll.name}'),
                    poll: poll,
                    myVotes: post.pollsVotes[poll.name] ?? const [],
                    busy: pollBusy.contains('${post.id}:${poll.name}'),
                    loggedIn: context.watch<AppState>().isLoggedIn,
                    onVote: (options) => onPollVote(poll, options),
                    onRemove: () => onPollVote(poll, null),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}
