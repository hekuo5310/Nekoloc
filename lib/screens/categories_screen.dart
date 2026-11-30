import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'category_topics_screen.dart';
import 'nodes_screen.dart';
import '../api/friendly_error.dart';

/// 分类浏览
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => CategoriesScreenState();
}

class CategoriesScreenState extends State<CategoriesScreen>
    with AutomaticKeepAliveClientMixin {
  List<Category>? _categories;
  String? _error;
  bool _loading = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final cats = await context.read<AppState>().api.categories();
      cats.sort((a, b) => (a.position ?? 99).compareTo(b.position ?? 99));
      if (!mounted) return;
      setState(() {
        _categories = cats;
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('分类'), actions: [
        IconButton(
          tooltip: '节点',
          icon: const Icon(Icons.hub_outlined),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const NodesScreen()),
          ),
        ),
      ]),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : _categories == null || _categories!.isEmpty
                  ? const EmptyView(text: '暂无分类')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
                        children: [
                          for (final cat in _categories!
                              .where((c) => c.parentId == null))
                            _buildCard(context, cat, scheme),
                        ],
                      ),
                    ),
    );
  }

  Widget _buildCard(BuildContext context, Category cat, ColorScheme scheme) {
    final children =
        _categories!.where((c) => c.parentId == cat.id).toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(cat),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cat.color.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      cat.name.isEmpty ? '#' : cat.name.substring(0, 1),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: cat.color,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Flexible(
                            child: Text(
                              cat.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (cat.readRestricted)
                            Padding(
                              padding: const EdgeInsets.only(left: 5),
                              child: Icon(Icons.lock_outline,
                                  size: 13, color: scheme.onSurfaceVariant),
                            ),
                        ]),
                        const SizedBox(height: 2),
                        Text(
                          '${cat.topicCount} 话题'
                          '${cat.memberCount > 0 ? ' · ${cat.memberCount} 成员' : ''}',
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      size: 18, color: scheme.onSurfaceVariant),
                ],
              ),
              if (cat.descriptionExcerpt.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  cat.descriptionExcerpt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12.5, height: 1.4, color: scheme.onSurfaceVariant),
                ),
              ],
              if (children.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final sub in children)
                      ActionChip(
                        backgroundColor: sub.color.withOpacity(0.14),
                        label: Text(sub.name,
                            style: TextStyle(
                              fontSize: 12,
                              color: sub.color,
                              fontWeight: FontWeight.w600,
                            )),
                        onPressed: () => _open(sub),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _open(Category cat) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CategoryTopicsScreen(
          categoryId: cat.id,
          categoryName: cat.name,
        ),
      ),
    );
  }
}
