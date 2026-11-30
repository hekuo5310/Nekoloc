import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/friendly_error.dart';
import '../app_state.dart';
import '../models.dart';
import '../nested_replies.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import '../widgets/post_actions.dart';
import '../widgets/post_body.dart';
import '../widgets/poll_card.dart';
import 'composer_screen.dart';
import 'public_profile_screen.dart';
import 'topic_detail_screen.dart';

/// 线程视图（话题详情的主体）：回复按图中的层级显示，可按热门、最新、最早排序。
/// 子回复较多的楼层可以继续展开，展开时只加载该楼的直接回复。
class NestedTopicView extends StatefulWidget {
  final int topicId;
  final String? slug;

  /// 非空时滚动到该帖子（收藏、搜索、通知跳转的楼层）。
  final int? focusPostId;

  /// 话题是否已关闭 / 归档：由详情页传入，避免每次回复前再取一遍话题。
  final bool canReply;

  /// 非空时只读：不提供投票、回复、收藏等入口。
  final bool readOnly;

  /// 线程加载 / 展开后回报当前已加载楼层的楼层号（供详情页上报阅读进度）。
  final void Function(List<int> postNumbers)? onPostNumbers;

  /// 显示在线程列表最前面的内容（话题头、红包、一楼）。
  final Widget? header;

  const NestedTopicView({
    super.key,
    required this.topicId,
    this.slug,
    this.focusPostId,
    this.canReply = true,
    this.readOnly = false,
    this.onPostNumbers,
    this.header,
  });

  @override
  State<NestedTopicView> createState() => _NestedTopicViewState();
}

class _NestedTopicViewState extends State<NestedTopicView> {
  static const _sorts = {'top': '热门', 'new': '最新', 'old': '最早'};

  final List<NestedNode> _roots = [];
  String _sort = 'top';
  int _page = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final Set<int> _expanding = {};
  final Set<int> _voting = {};
  final Set<int> _bookmarking = {};
  /// 每个投票自己的忙碌标记："postId:pollName"。
  final Set<String> _pollBusy = {};
  /// 行 key：定位到某一楼时滚过去。
  final Map<int, GlobalKey> _rowKeys = {};
  /// 线程列表的滚动控制器（定位时先粗滚让目标行被构建出来）。
  final ScrollController _scroll = ScrollController();
  int? _focusedPostId;
  /// 首次根回复加载后，取到定位楼层之前，把目标楼层的直接回复逐页补齐。
  bool _focusing = false;
  /// 每个楼层下一次展开要取的页码（站点按游标翻页）。
  final Map<int, int> _childPages = {};

  String get _slug => (widget.slug == null || widget.slug!.isEmpty) ? 'topic' : widget.slug!;

  /// 线程里出现过的楼层号发生变化时通知详情页，用于阅读进度上报。
  late final void Function(List<int> postNumbers)? _onSeen;

  @override
  void initState() {
    super.initState();
    _onSeen = widget.onPostNumbers;
    _loadRoots(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 把当前线程里所有楼层的楼层号回报给详情页。
  void _reportNumbers() {
    final callback = _onSeen;
    if (callback == null) return;
    final numbers = flattenNested(_roots)
        .map((n) => n.post.postNumber)
        .where((n) => n > 1)
        .toSet()
        .toList()
      ..sort();
    callback(numbers);
  }

  Future<void> _loadRoots({required bool reset}) async {
    if (_busy) return;
    final page = reset ? 0 : _page + 1;
    setState(() {
      _busy = true;
      if (reset) _loading = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().api.nestedTopic(
            widget.topicId,
            slug: _slug,
            sort: _sort,
            page: page,
          );
      if (!mounted) return;
      final blocked = context.read<AppState>().blockedUsernames;
      setState(() {
        if (reset) _roots.clear();
        _roots.addAll(r.roots
            .where((m) => !blocked.contains(m['username']?.toString()))
            .map((m) => NestedNode.fromJson(m)));
        _page = page;
        _hasMore = r.hasMore;
      });
      _reportNumbers();
      if (widget.focusPostId != null && _focusedPostId == null) {
        unawaited(_locate(widget.focusPostId!));
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _expand(NestedNode node) async {
    final id = node.post.id;
    if (_expanding.contains(id)) return;
    setState(() => _expanding.add(id));
    try {
      final page = _childPages[id] ?? 0;
      final r = await context.read<AppState>().api.nestedChildren(
            widget.topicId,
            node.post.postNumber,
            slug: _slug,
            sort: _sort,
            page: page,
          );
      if (!mounted) return;
      final blocked = context.read<AppState>().blockedUsernames;
      final seen = node.children.map((c) => c.post.id).toSet();
      final fresh = r.children
          .where((m) => !blocked.contains(m['username']?.toString()))
          .map((m) => NestedNode.fromJson(m, depth: node.depth + 1))
          .where((c) => seen.add(c.post.id))
          .toList();
      setState(() {
        _childPages[id] = page + 1;
        node.children.addAll(fresh);
        node.moreCount = r.hasMore
            ? (node.moreCount - fresh.length).clamp(1, 1 << 30)
            : 0;
      });
      _reportNumbers();
    } catch (e) {
      if (mounted) _toast('展开失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _expanding.remove(id));
    }
  }

  void _changeSort(String sort) {
    if (sort == _sort) return;
    _childPages.clear();
    setState(() => _sort = sort);
    _loadRoots(reset: true);
  }

  /// 定位到某一楼：先逐层展开子回复；仍未出现时继续取根回复的后续页。
  /// 线程接口只能按父楼层翻页，补不到时提示在完整话题中查看。
  Future<void> _locate(int postId) async {
    if (_focusing) return;
    _focusing = true;
    try {
      for (var round = 0; round < 12; round++) {
        final rows = flattenThread(_roots);
        final index = rows.indexWhere((r) => r.node.post.id == postId);
        if (index >= 0) {
          setState(() => _focusedPostId = postId);
          await _scrollToRow(index, postId);
          return;
        }
        final pending = flattenNested(_roots)
            .where((n) => n.moreCount > 0 && !_expanding.contains(n.post.id))
            .toList();
        if (pending.isNotEmpty) {
          for (final node in pending.take(6)) {
            await _expand(node);
          }
          continue;
        }
        // 子回复里找不到：目标可能是还没加载的根回复。
        if (!_hasMore || _busy) break;
        await _loadRoots(reset: false);
      }
      if (mounted) _toast('该回复不在当前线程的已加载范围内');
    } finally {
      _focusing = false;
    }
  }

  /// 懒加载列表里目标行尚未构建时，按大致比例滚动把它带进构建范围，再精确对齐。
  Future<void> _scrollToRow(int index, int postId) async {
    final controller = _scroll;
    final total = flattenThread(_roots).length;
    if (controller.hasClients && total > 0 && index > 0) {
      // 先粗滚到大概位置，触发 SliverList 构建目标附近的条目。
      final position = controller.position;
      final fraction = index / total;
      controller.jumpTo(
        (position.minScrollExtent +
                (position.maxScrollExtent - position.minScrollExtent) * fraction)
            .clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    // 行构建出来后精确滚动到它；最坏情况下多试几次。
    for (var attempt = 0; attempt < 6; attempt++) {
      final ctx = _rowKeys[postId]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 240),
          alignment: 0.1,
        );
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _vote(NestedNode node, String direction) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      _toast('请先登录');
      return;
    }
    final id = node.post.id;
    if (_voting.contains(id)) return;
    setState(() => _voting.add(id));
    try {
      final target = node.post.voteDirection == direction ? 'none' : direction;
      final result = await app.api.castPostVote(id, target);
      if (!mounted) return;
      setState(() {
        final latest = node.post;
        node.post = latest.copyWith(
          likeCount: toInt(result['like_count']) ?? latest.likeCount,
          likedByMe: result.containsKey('acted')
              ? result['acted'] == true
              : latest.likedByMe,
          voteScore: toInt(result['vote_score']) ?? latest.voteScore,
          voteDirection: result['vote_direction']?.toString() ?? target,
          canVoteDown: result.containsKey('can_vote_down')
              ? result['can_vote_down'] == true
              : latest.canVoteDown,
        );
      });
    } catch (e) {
      _toast('投票失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _voting.remove(id));
    }
  }

  Future<void> _reply(NestedNode node) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      _toast('请先登录');
      return;
    }
    if (!widget.canReply) {
      _toast('该话题已关闭，无法回复');
      return;
    }
    final ok = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ComposerScreen(
          isNewTopic: false,
          topicId: widget.topicId,
          replyToPostNumber: node.post.postNumber,
          hint: '回复 #${node.post.postNumber} ${node.post.username}',
        ),
      ),
    );
    if (ok == true && mounted) _loadRoots(reset: true);
  }

  /// 投票与投票请求分开记录忙碌状态：投票中的楼层不阻塞其它操作，也不会重复提交。
  Future<void> _pollVote(
      NestedNode node, PostPoll poll, List<String>? options) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      _toast('请先登录');
      return;
    }
    final key = '${node.post.id}:${poll.name}';
    if (_pollBusy.contains(key) || !poll.canVote) return;
    if (options != null && !poll.validSelection(options.toSet())) {
      _toast('请选择 ${poll.minimum}–${poll.maximum} 项');
      return;
    }
    setState(() => _pollBusy.add(key));
    try {
      final result = options == null
          ? await app.api.removePollVote(node.post.id, poll.name)
          : await app.api.votePoll(node.post.id, poll.name, options);
      if (!mounted) return;
      if (result.poll == null || result.vote == null) {
        await _loadRoots(reset: true);
        return;
      }
      setState(() {
        node.post = node.post.copyWith(
          polls: node.post.polls
              .map((item) => item.name == poll.name ? result.poll! : item)
              .toList(),
          pollsVotes: {...node.post.pollsVotes, poll.name: result.vote!},
        );
      });
    } catch (e) {
      _toast('投票操作失败：${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _pollBusy.remove(key));
    }
  }

  Future<void> _toggleBookmark(NestedNode node, PostActions actions) async {
    final id = node.post.id;
    if (_bookmarking.contains(id)) return;
    setState(() => _bookmarking.add(id));
    final updated = await actions.toggleBookmark(node.post, widget.topicId);
    if (!mounted) return;
    setState(() {
      _bookmarking.remove(id);
      if (updated != null) node.post = updated;
    });
  }

  Future<void> _onMore(String action, NestedNode node, PostActions actions) async {
    if (action == 'copy') {
      actions.copyLink(node.post.postNumber);
    } else if (action == 'bookmark') {
      await _toggleBookmark(node, actions);
    } else if (action == 'source') {
      await actions.showSource(node.post);
    } else if (action == 'report') {
      await actions.report(node.post);
    } else if (action == 'edit') {
      if (await actions.edit(node.post) && mounted) _loadRoots(reset: true);
    } else if (action == 'delete') {
      final result = await actions.delete(node.post);
      if (result != null && mounted) _loadRoots(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = flattenThread(_roots);
    final actions = PostActions(context, topicId: widget.topicId, slug: widget.slug);

    // 线程与话题头、一楼放在同一个滚动视图里，这样一楼很长时也能完整滚动，
    // 不会把它挤在固定区域里被裁掉。
    return CustomScrollView(
      controller: _scroll,
      slivers: [
          if (widget.header != null)
            SliverToBoxAdapter(child: widget.header!),
          SliverToBoxAdapter(child: _sortBar(scheme)),
          if (_loading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: LoadingView(width: 180),
              ),
            )
          else if (_error != null && _roots.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: ErrorView(
                  message: _error!,
                  onRetry: () => _loadRoots(reset: true),
                ),
              ),
            )
          else if (rows.isEmpty)
            const SliverToBoxAdapter(
              child: EmptyView(text: '还没有回复', icon: Icons.forum_outlined),
            )
          else ...[
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final row = rows[i];
                final key = _rowKeys.putIfAbsent(row.node.post.id, GlobalKey.new);
                return Container(
                  key: key,
                  color: _focusedPostId == row.node.post.id
                      ? scheme.primary.withOpacity(0.08)
                      : null,
                  child: _ThreadRowView(
                    row: row,
                    topicId: widget.topicId,
                    onExpand: () => _expand(row.node),
                    onVote: (direction) => _vote(row.node, direction),
                    onReply: () => _reply(row.node),
                    onMore: (action) => _onMore(action, row.node, actions),
                    onOpenProfile: (username) => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => PublicProfileScreen(username: username)),
                    ),
                    readOnly: widget.readOnly,
                    onPollVote: (poll, options) =>
                        _pollVote(row.node, poll, options),
                    voting: _voting.contains(row.node.post.id),
                    expanding: _expanding.contains(row.node.post.id),
                    pollBusy: _pollBusy,
                  ),
                );
              },
            ),
            if (_hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: TextButton(
                      onPressed: _busy ? null : () => _loadRoots(reset: false),
                      child: Text(_busy ? '加载中…' : '加载更多回复'),
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
      ],
    );
  }

  Widget _sortBar(ColorScheme scheme) => SizedBox(
        height: 40,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '全部回复',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '排序',
              onSelected: _changeSort,
              itemBuilder: (_) => [
                for (final e in _sorts.entries)
                  PopupMenuItem(
                    value: e.key,
                    child: Text(e.value, style: TextStyle(
                      fontWeight:
                          e.key == _sort ? FontWeight.w700 : FontWeight.normal,
                    )),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.swap_vert, size: 17),
                  const SizedBox(width: 3),
                  Text(_sorts[_sort] ?? '',
                      style: const TextStyle(fontSize: 12.5)),
                ]),
              ),
            ),
          ],
        ),
      );
}

/// 一行线程：左侧连接线 + 头像 + 内容（图中的评论布局）。
class _ThreadRowView extends StatelessWidget {
  final ThreadRow row;
  final int topicId;
  final VoidCallback onExpand;
  final ValueChanged<String> onVote;
  final VoidCallback onReply;
  final ValueChanged<String> onMore;
  final ValueChanged<String> onOpenProfile;
  final bool readOnly;
  final bool voting;
  final bool expanding;
  final Set<String> pollBusy;
  final void Function(PostPoll poll, List<String>? options) onPollVote;

  const _ThreadRowView({
    required this.row,
    required this.topicId,
    required this.onExpand,
    required this.onVote,
    required this.onReply,
    required this.onMore,
    required this.onOpenProfile,
    required this.readOnly,
    required this.voting,
    required this.expanding,
    required this.pollBusy,
    required this.onPollVote,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final post = row.node.post;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Rails(rails: row.rails, depth: row.node.depth, muted: muted),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () => onOpenProfile(post.username),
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
                            Row(
                              children: [
                                Flexible(
                                  child: GestureDetector(
                                    onTap: () => onOpenProfile(post.username),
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
                                if (post.postNumber == 1)
                                  Container(
                                    margin: const EdgeInsets.only(left: 5),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 1),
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
                                const SizedBox(width: 6),
                                Text(timeAgo(post.createdAt),
                                    style: TextStyle(fontSize: 10.5, color: muted)),
                                const Spacer(),
                                SizedBox(
                                  height: 24,
                                  width: 28,
                                  child: PopupMenuButton<String>(
                                    padding: EdgeInsets.zero,
                                    tooltip: '更多',
                                    onSelected: onMore,
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(
                                          value: 'copy', child: Text('复制楼层链接')),
                                      PopupMenuItem(
                                        value: 'bookmark',
                                        child: Text(post.bookmarked
                                            ? '取消收藏此楼层'
                                            : '收藏此楼层'),
                                      ),
                                      if (post.canEdit)
                                        const PopupMenuItem(
                                            value: 'edit', child: Text('编辑帖子')),
                                      if (post.canDelete)
                                        const PopupMenuItem(
                                            value: 'delete', child: Text('删除帖子')),
                                      const PopupMenuItem(
                                          value: 'source', child: Text('查看源码')),
                                      const PopupMenuItem(
                                          value: 'report', child: Text('举报帖子')),
                                    ],
                                    icon: Icon(Icons.more_vert, size: 17, color: muted),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            PostBody(
                              post: post,
                              topicId: topicId,
                              onOpenTopic: (id) => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TopicDetailScreen(topicId: id),
                                ),
                              ),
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
                            const SizedBox(height: 2),
                            _ActionRow(
                              post: post,
                              muted: muted,
                              onLike: () => onVote('up'),
                              onReply: readOnly ? null : onReply,
                              onShare: () => onMore('copy'),
                              onDislike: () => onVote('down'),
                              voting: voting,
                            ),
                            if (row.node.moreCount > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: TextButton.icon(
                                  onPressed: expanding ? null : onExpand,
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding:
                                        const EdgeInsets.symmetric(horizontal: 4),
                                  ),
                                  icon: Icon(
                                    Icons.subdirectory_arrow_right,
                                    size: 16,
                                    color: scheme.primary,
                                  ),
                                  label: Text(
                                    expanding
                                        ? '加载中…'
                                        : row.node.children.isEmpty
                                            ? '展开 ${row.node.moreCount} 条回复'
                                            : '展开更多回复（${row.node.moreCount}）',
                                    style: TextStyle(
                                        fontSize: 12.5, color: scheme.primary),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 左侧连接线：每级祖先一根竖线，最后一级在头像高度处拐进来（Nekogram 的评论连线）。
class _Rails extends StatelessWidget {
  final List<bool> rails;
  final int depth;
  final Color muted;

  const _Rails({required this.rails, required this.depth, required this.muted});

  @override
  Widget build(BuildContext context) {
    if (depth == 0) return const SizedBox(width: 10);
    const step = 16.0;
    final color = muted.withOpacity(0.35);
    return SizedBox(
      width: depth * step,
      child: CustomPaint(
        painter: _RailPainter(rails: rails, color: color, step: step),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  final List<bool> rails;
  final Color color;
  final double step;

  _RailPainter({required this.rails, required this.color, required this.step});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    // rails[i] 表示第 i 级祖先（从根算起）在当前行之后仍有兄弟回复。
    for (var i = 0; i < rails.length; i++) {
      if (!rails[i]) continue;
      final x = i * step + step / 2;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // 最后一级：从父节点的竖线拐到当前头像处。
    final lastX = (rails.length - 1) * step + step / 2;
    final endX = rails.length * step;
    final cornerY = size.height * 0.28;
    canvas.drawPath(
      Path()
        ..moveTo(lastX, 0)
        ..lineTo(lastX, cornerY - 6)
        ..quadraticBezierTo(lastX, cornerY, lastX + 6, cornerY)
        ..lineTo(endX, cornerY),
      paint,
    );
  }

  @override
  bool shouldRepaint(_RailPainter oldDelegate) =>
      oldDelegate.rails != rails || oldDelegate.color != color;
}

/// 帖子底部的操作条：赞成 / 反对 / 回复 / 分享（对应图中的投票、回复、分享）。
class _ActionRow extends StatelessWidget {
  final Post post;
  final Color muted;
  final VoidCallback onLike;
  final VoidCallback? onReply;
  final VoidCallback onShare;
  final VoidCallback onDislike;
  final bool voting;

  const _ActionRow({
    required this.post,
    required this.muted,
    required this.onLike,
    required this.onReply,
    required this.onShare,
    required this.onDislike,
    required this.voting,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final score = post.voteScore;
    final up = post.voteDirection == 'up';
    final down = post.voteDirection == 'down';
    return Row(
      children: [
        _Action(
          icon: up ? Icons.arrow_circle_up : Icons.arrow_circle_up_outlined,
          label: (score ?? post.likeCount) <= 0 ? '' : '${score ?? post.likeCount}',
          color: up ? scheme.primary : muted,
          onTap: voting ? null : onLike,
        ),
        _Action(
          icon: down ? Icons.arrow_circle_down : Icons.arrow_circle_down_outlined,
          label: '',
          color: down ? scheme.error : muted,
          onTap: voting || (!post.canVoteDown && !down) ? null : onDislike,
        ),
        _Action(
          icon: Icons.chat_bubble_outline,
          label: '回复',
          color: muted,
          onTap: onReply,
        ),
        _Action(
          icon: Icons.ios_share,
          label: '分享',
          color: muted,
          onTap: onShare,
        ),
      ],
    );
  }
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _Action({
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17, color: color),
          if (label.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 12.5, color: color)),
          ],
        ]),
      ),
    );
  }
}
