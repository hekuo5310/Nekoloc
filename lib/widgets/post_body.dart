import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../util.dart';
import 'image_viewer.dart';

/// 提取 HTML 中所有 http(s) 图片地址（供全屏查看器翻页）
List<String> extractPostImages(String cookedHtml) {
  return RegExp(r'<img\b[^>]*\bsrc="([^"]+)"', caseSensitive: false)
      .allMatches(cookedHtml)
      .map((m) => Uri.parse(AppState.baseUrl).resolve(m.group(1)!).toString())
      .where((url) => url.startsWith('https://') || url.startsWith('http://'))
      .toList();
}

/// 帖子正文：Discourse 原生 HTML 富文本（引用、代码、图片、视频占位、链接跳转）。
/// 话题详情与线程视图共用，保证两处观感一致。
class PostBody extends StatelessWidget {
  final Post post;
  final int topicId;

  /// 站内话题链接的跳转由调用方决定（详情页会压栈打开）。
  final void Function(int topicId)? onOpenTopic;

  const PostBody({
    super.key,
    required this.post,
    required this.topicId,
    this.onOpenTopic,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;

    if (post.hidden) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withOpacity(0.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text('该帖已被社区隐藏', style: TextStyle(color: muted)),
      );
    }

    return HtmlWidget(
      post.cooked,
      onTapUrl: (url) async {
        final uri = Uri.parse(AppState.baseUrl).resolve(url);
        if (uri.scheme != 'https' && uri.scheme != 'http') return true;
        final id = inAppTopicId(uri, Uri.parse(AppState.baseUrl));
        if (id != null && onOpenTopic != null) {
          onOpenTopic!(id);
          return true;
        }
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return true;
      },
      customWidgetBuilder: (element) {
        if (element.classes.contains('poll') &&
            post.polls.any((poll) =>
                poll.name ==
                (element.attributes['data-poll'] ??
                    element.attributes['data-poll-name']))) {
          return const SizedBox.shrink();
        }
        if (element.classes.contains('video-embed')) {
          final provider = element.attributes['data-provider'] ?? '';
          final id = element.attributes['data-video-id'] ?? '';
          final youtube = provider == 'youtube' && id.isNotEmpty;
          final bilibili = provider == 'bilibili' && id.isNotEmpty;
          final url = youtube
              ? 'https://www.youtube.com/watch?v=${Uri.encodeComponent(id)}'
              : bilibili
                  ? 'https://www.bilibili.com/video/${Uri.encodeComponent(id)}'
                  : '${AppState.baseUrl}/t/$topicId/${post.postNumber}';
          return InkWell(
            onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 6),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                const Icon(Icons.play_circle_outline),
                const SizedBox(width: 8),
                Expanded(child: Text(youtube
                    ? 'YouTube 视频（点击观看）'
                    : bilibili
                        ? '哔哩哔哩视频（点击观看）'
                        : '视频（点击在网页版观看）')),
              ]),
            ),
          );
        }
        if (element.localName != 'img') return null;
        final rawSrc = element.attributes['src'] ?? '';
        final src = Uri.parse(AppState.baseUrl).resolve(rawSrc).toString();
        if (!src.startsWith('https://') && !src.startsWith('http://')) return null;
        final images = extractPostImages(post.cooked);
        final index = images.indexOf(src);
        return GestureDetector(
          onTap: () => ImageViewer.show(
            context,
            urls: images,
            initialIndex: index < 0 ? 0 : index,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: CachedNetworkImage(
              imageUrl: src,
              fit: BoxFit.contain,
              placeholder: (_, __) => const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
              errorWidget: (_, __, ___) => const SizedBox(
                height: 120,
                child: Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
        );
      },
      customStylesBuilder: (element) {
        switch (element.localName) {
          case 'blockquote':
            return {
              'border-left': '3px solid ${cssHex(scheme.primary)}',
              'background': cssHex(scheme.surfaceContainerHighest),
              'padding': '8px 12px',
              'margin': '8px 0',
              'border-radius': '6px',
            };
          case 'pre':
            return {
              'background': cssHex(scheme.surfaceContainerHighest),
              'padding': '12px',
              'border-radius': '8px',
            };
          case 'code':
            return {'font-family': 'monospace', 'font-size': '13px'};
          case 'a':
            return {'color': cssHex(scheme.primary)};
          case 'img':
            return {'max-width': '100%', 'border-radius': '8px'};
        }
        return null;
      },
    );
  }
}

/// 作者名旁的徽章（黄金会员 / 认证商家）。
class AuthorBadge extends StatelessWidget {
  final Post post;
  final String? roleLabel;
  final Color? roleColor;

  const AuthorBadge({super.key, required this.post, this.roleLabel, this.roleColor});

  @override
  Widget build(BuildContext context) {
    final label = post.authorGroup?.label ?? post.authorTitle;
    if ((label ?? '').isEmpty && roleLabel == null) return const SizedBox.shrink();
    final color = roleColor ?? post.authorGroup?.color ?? NL.darkTextMuted;
    return Container(
      margin: const EdgeInsets.only(left: 5),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withOpacity(0.16),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (roleLabel != null)
          Text(
            roleLabel!,
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w700, color: color),
          ),
        if (roleLabel != null && (label ?? '').isNotEmpty)
          Text(' · ', style: TextStyle(fontSize: 10, color: color)),
        if ((label ?? '').isNotEmpty)
          Text(
            label!,
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w600, color: color),
          ),
      ]),
    );
  }
}
