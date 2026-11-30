import 'package:flutter/material.dart';

/// Nekogram 风格的界面元素：分组列表、设置行、分段筛选、聊天气泡与底部导航。
///
/// 这里只提供排版与形态，颜色仍取自主题（NodeLoc 松石绿 / 橘橙）。
class NekoSection extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  const NekoSection({
    super.key,
    this.title,
    required this.children,
    this.margin = const EdgeInsets.fromLTRB(10, 8, 10, 0),
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              child: Text(
                title!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Material(
              color: scheme.surface,
              child: Column(children: children),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组之间统一的分隔线（Nekogram 的列表行内缩进分隔）。
class NekoDivider extends StatelessWidget {
  final double indent;
  const NekoDivider({super.key, this.indent = 16});

  @override
  Widget build(BuildContext context) => Divider(
        height: 0.8,
        thickness: 0.8,
        indent: indent,
        endIndent: indent,
        color: Theme.of(context).colorScheme.outlineVariant.withOpacity(0.5),
      );
}

/// Nekogram 式列表行：图标 + 文案 + 可选副标题 + 尾部箭头 / 控件。
class NekoTile extends StatelessWidget {
  final IconData leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? leadingColor;
  final Color? titleColor;

  const NekoTile({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.leadingColor,
    this.titleColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(leading, size: 21, color: leadingColor ?? scheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: titleColor ?? scheme.onSurface,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 10), trailing!],
          ],
        ),
      ),
    );
  }
}

/// Nekogram 式底部导航：选中项用胶囊背景，图标与文字紧贴。
class NekoNavigationBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<({Widget icon, Widget selectedIcon, String label, int? badge})> destinations;

  const NekoNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              for (var i = 0; i < destinations.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onDestinationSelected(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            IconTheme(
                              data: IconThemeData(
                                size: 23,
                                color: i == selectedIndex
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              child: i == selectedIndex
                                  ? destinations[i].selectedIcon
                                  : destinations[i].icon,
                            ),
                            if ((destinations[i].badge ?? 0) > 0)
                              Positioned(
                                right: -8,
                                top: -4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: scheme.secondary,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    (destinations[i].badge ?? 0) > 99
                                        ? '99+'
                                        : '${destinations[i].badge}',
                                    style: const TextStyle(
                                        fontSize: 9.5, color: Colors.white),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          destinations[i].label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: i == selectedIndex
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: i == selectedIndex
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶部分段筛选（Nekogram 的 Chat 文件夹式 segmented control）。
class NekoSegmentedFilter extends StatelessWidget {
  final List<(String, String)> items;
  final String selected;
  final ValueChanged<String> onSelected;

  const NekoSegmentedFilter({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        children: [
          for (final (value, label) in items)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onSelected(value),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: value == selected
                        ? scheme.primary.withOpacity(0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: value == selected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: value == selected ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Nekogram 聊天式气泡：自己的消息靠右、对方的靠左，圆角一端更小。
class NekoChatBubble extends StatelessWidget {
  final Widget child;
  final bool mine;

  const NekoChatBubble({super.key, required this.child, required this.mine});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = const Radius.circular(14);
    return Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mine ? scheme.primary.withOpacity(0.16) : scheme.surface,
        borderRadius: BorderRadius.only(
          topLeft: mine ? radius : const Radius.circular(4),
          topRight: mine ? const Radius.circular(4) : radius,
          bottomLeft: radius,
          bottomRight: radius,
        ),
      ),
      child: child,
    );
  }
}
