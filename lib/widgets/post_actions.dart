import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/discourse_api.dart';
import '../api/friendly_error.dart';
import '../app_state.dart';
import '../models.dart';
import '../screens/composer_screen.dart';

/// 帖子（楼层）的通用动作：复制链接、收藏、查看源码、举报、编辑、删除。
/// 话题详情与线程视图共用；回调只在动作真正可用时执行，失败的提示统一走 SnackBar。
class PostActions {
  final BuildContext context;
  final int topicId;
  final String? slug;

  PostActions(this.context, {required this.topicId, this.slug});

  String linkFor(int postNumber) =>
      '${AppState.baseUrl}/t/${slug ?? topicId}/$topicId/$postNumber';

  void copyLink(int postNumber) {
    Clipboard.setData(ClipboardData(text: linkFor(postNumber)));
    toast('链接已复制');
  }

  void toast(String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> showSource(Post post) async {
    final api = context.read<AppState>().api;
    try {
      final raw = await api.postRaw(post.id);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('#${post.postNumber} 源码'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(child: SelectableText(raw)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          ],
        ),
      );
    } catch (e) {
      toast('无法读取源码：${friendlyError(e)}');
    }
  }

  Future<void> report(Post post) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      toast('请先登录');
      return;
    }
    try {
      final reasons = await app.api.postFlagReasons(username: post.username);
      if (!context.mounted) return;
      if (reasons.isEmpty) {
        toast('站点暂未提供可用的举报理由');
        return;
      }
      final sent = await showDialog<bool>(
        context: context,
        builder: (_) => PostReportDialog(postId: post.id, reasons: reasons),
      );
      if (sent == true) toast('举报已提交');
    } catch (e) {
      toast('获取举报理由失败：${friendlyError(e)}');
    }
  }

  /// 收藏 / 取消收藏某一楼；返回更新后的帖子。
  Future<Post?> toggleBookmark(Post post, int topicId) async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) {
      toast('请先登录');
      return null;
    }
    try {
      if (post.bookmarked) {
        var bid = post.bookmarkId;
        var page = 0;
        int? topicBookmarkId;
        final seen = <int>{};
        while (bid == null) {
          final list = await app.api.bookmarks(app.user!.username, page: page++);
          final unseen = list.where((b) => seen.add(b.id)).toList();
          bid = bookmarkIdForPost(unseen, post.id, topicId, allowTopicBookmark: false);
          if (post.postNumber == 1) {
            for (final bookmark in unseen) {
              if (bookmark.postId == null && bookmark.topicId == topicId) {
                topicBookmarkId ??= bookmark.id;
              }
            }
          }
          if (unseen.isEmpty) break;
        }
        bid ??= topicBookmarkId;
        if (bid == null) throw ApiException('找不到此楼层的收藏记录，请刷新后重试');
        await app.api.removeBookmark(bid);
        toast('已取消收藏');
        return post.copyWith(bookmarked: false, clearBookmarkId: true);
      }
      final id = await app.api.addBookmark(post.id);
      toast('已收藏楼层');
      return post.copyWith(bookmarked: true, bookmarkId: id);
    } catch (e) {
      toast('收藏操作失败：${friendlyError(e)}');
      return null;
    }
  }

  /// 编辑帖子：成功后返回 true，由调用方决定刷新方式。
  Future<bool> edit(Post post) async {
    final app = context.read<AppState>();
    try {
      final raw = await app.api.postRaw(post.id);
      if (!context.mounted) return false;
      final changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => ComposerScreen(editPostId: post.id, initialRaw: raw)),
      );
      return changed == true;
    } catch (e) {
      toast('无法编辑：${friendlyError(e)}');
      return false;
    }
  }

  /// 删除帖子；删除一楼会删除整个话题并先确认。
  /// 返回 null 表示用户取消或删除失败，否则返回是否删除了整个话题。
  Future<bool?> delete(Post post) async {
    final whole = post.postNumber == 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(whole ? '删除话题' : '删除帖子'),
        content: Text(whole ? '删除一楼会删除整个话题，确定吗？' : '确定删除 #${post.postNumber} 吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return null;
    try {
      await context.read<AppState>().api.deletePost(post.id);
      toast('已删除');
      return whole;
    } catch (e) {
      toast('删除失败：${friendlyError(e)}');
      return null;
    }
  }
}

/// 举报帖子对话框：选择理由，必要时补充说明。
class PostReportDialog extends StatefulWidget {
  final int postId;
  final List<PostFlagReason> reasons;
  const PostReportDialog({super.key, required this.postId, required this.reasons});

  @override
  State<PostReportDialog> createState() => _PostReportDialogState();
}

class _PostReportDialogState extends State<PostReportDialog> {
  final _note = TextEditingController();
  PostFlagReason? _selected;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _selected;
    if (reason == null ||
        _sending ||
        (reason.requireMessage && _note.text.trim().isEmpty)) {
      return;
    }
    setState(() { _sending = true; _error = null; });
    try {
      await context.read<AppState>().api.flagPost(widget.postId, reason, _note.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('举报帖子'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final reason in widget.reasons)
              RadioListTile<int>(
                dense: true,
                title: Text(reason.name),
                value: reason.id,
                groupValue: _selected?.id,
                onChanged: _sending ? null : (_) => setState(() {
                  _selected = reason;
                  _note.clear();
                }),
              ),
            if (_selected?.requireMessage == true)
              TextField(
                controller: _note,
                maxLines: 3,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: '补充说明（必填）',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: _sending ? null : () => Navigator.pop(context),
          child: const Text('取消')),
      FilledButton(
        onPressed: _selected == null || _sending ||
            (_selected!.requireMessage && _note.text.trim().isEmpty)
            ? null : _submit,
        child: Text(_sending ? '提交中…' : '提交举报'),
      ),
    ],
  );
}
