import 'package:flutter_test/flutter_test.dart';
import 'package:nodeloc_app/nested_replies.dart';

NestedNode _node(int id, {List<int> childIds = const []}) => NestedNode.fromJson({
      'id': id,
      'post_number': id,
      'username': 'u$id',
      'cooked': '',
      'like_count': 0,
      if (childIds.isNotEmpty) 'direct_reply_count': childIds.length,
      'children': [
        for (final c in childIds)
          {'id': c, 'post_number': c, 'username': 'u$c', 'cooked': '', 'like_count': 0},
      ],
    });

void main() {
  test('子树展开顺序为先父后子，深度正确', () {
    final root = NestedNode.fromJson({
      'id': 1, 'post_number': 1, 'username': 'a', 'cooked': '', 'like_count': 0,
      'direct_reply_count': 2,
      'children': [
        {
          'id': 2, 'post_number': 2, 'username': 'b', 'cooked': '', 'like_count': 0,
          'direct_reply_count': 1,
          'children': [
            {'id': 3, 'post_number': 3, 'username': 'c', 'cooked': '', 'like_count': 0},
          ],
        },
        {'id': 4, 'post_number': 4, 'username': 'd', 'cooked': '', 'like_count': 0},
      ],
    });
    final flat = flattenNested([root]);
    expect(flat.map((n) => n.post.id), [1, 2, 3, 4]);
    expect(flat.map((n) => n.depth), [0, 1, 2, 1]);
  });

  test('未加载的直接回复数记入 moreCount', () {
    final n = NestedNode.fromJson({
      'id': 1, 'username': 'a', 'cooked': '', 'like_count': 0,
      'direct_reply_count': 5,
      'children': [
        {'id': 2, 'username': 'b', 'cooked': '', 'like_count': 0},
      ],
    });
    expect(n.moreCount, 4);
    expect(n.children.length, 1);
  });

  test('缩进在超过最大深度后停止增长', () {
    expect(indentFor(0), 0);
    expect(indentFor(2), 24);
    expect(indentFor(9), indentFor(5));
  });

  test('线程展开保留连接线状态：只有后面还有兄弟时才向下延伸', () {
    // 根 1 有两个子回复（2、3），2 还有一个子回复 4。
    final two = _node(2);
    two.children.add(_node(4));
    final roots = [
      _node(1)
        ..children.addAll([two, _node(3)]),
    ];
    final rows = flattenThread(roots);
    expect(rows.map((r) => r.node.post.id), [1, 2, 4, 3]);
    // 根回复没有祖先连接线。
    expect(rows[0].rails, isEmpty);
    // 回复 2 是根 1 的第一个孩子，后面还有回复 3，所以连接线要继续。
    expect(rows[1].rails, [true]);
    // 回复 4 位于回复 2 下面：根 1 的线继续，回 2 后面没有兄弟，线在此结束。
    expect(rows[2].rails, [true, false]);
    // 回复 3 是根 1 的最后一个孩子。
    expect(rows[3].rails, [false]);
  });
}
