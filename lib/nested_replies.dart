import 'models.dart';

/// 嵌套回复树的节点。站点在嵌套视图中把直接回复内联在 children 中，
/// 更深的回复通过 children 接口按需展开，[moreCount] 表示尚未加载的直接回复数。
class NestedNode {
  Post post;
  final int depth;
  final List<NestedNode> children;
  int moreCount;

  NestedNode({
    required this.post,
    required this.depth,
    List<NestedNode>? children,
    this.moreCount = 0,
  }) : children = children ?? <NestedNode>[];

  /// 从接口 JSON 构建整棵子树。
  factory NestedNode.fromJson(Map json, {int depth = 0}) {
    final post = Post.fromJson(json);
    final kids = ((json['children'] as List?) ?? const [])
        .whereType<Map>()
        .map((c) => NestedNode.fromJson(c, depth: depth + 1))
        .toList();
    final direct = json['direct_reply_count'] is num ? (json['direct_reply_count'] as num).toInt() : 0;
    final more = direct - kids.length;
    return NestedNode(
      post: post,
      depth: depth,
      children: kids,
      moreCount: more < 0 ? 0 : more,
    );
  }
}

/// 按阅读顺序展开为一维列表（先父后子），用于 ListView 渲染。
List<NestedNode> flattenNested(List<NestedNode> roots) {
  final out = <NestedNode>[];
  void walk(NestedNode n) {
    out.add(n);
    for (final c in n.children) {
      walk(c);
    }
  }

  for (final r in roots) {
    walk(r);
  }
  return out;
}

/// 线程中的一行：除节点本身外，带上每一级祖先的连接线状态。
/// [rails] 的长度等于节点深度，元素为 true 表示该级祖先后面还有回复，
/// 连接线要继续画到这一行下面；最后一级总是从这个回复的父节点接进来。
class ThreadRow {
  final NestedNode node;
  final List<bool> rails;

  const ThreadRow(this.node, this.rails);
}

/// 按 Telegram / Nekogram 的评论线程顺序展开：父回复后面紧跟它的整棵子树。
List<ThreadRow> flattenThread(List<NestedNode> roots) {
  final out = <ThreadRow>[];
  void walk(NestedNode n, List<bool> rails) {
    out.add(ThreadRow(n, rails));
    for (var i = 0; i < n.children.length; i++) {
      walk(n.children[i], [...rails, i < n.children.length - 1]);
    }
  }

  for (final r in roots) {
    walk(r, const []);
  }
  return out;
}

/// 缩进宽度：超过一定深度后不再继续右移，避免窄屏上内容被挤没。
double indentFor(int depth, {double step = 12, int maxDepth = 5}) =>
    (depth > maxDepth ? maxDepth : depth) * step;
