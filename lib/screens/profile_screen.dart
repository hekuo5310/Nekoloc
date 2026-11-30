import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../widgets/checkin_card.dart';
import 'profile_edit_screen.dart';
import 'badges_screen.dart';
import 'points_history_screen.dart';
import 'apps_screen.dart';
import 'security_screen.dart';
import 'upgrade_progress_screen.dart';
import '../models.dart';
import '../update_checker.dart';
import '../util.dart';
import '../widgets/common.dart';
import '../widgets/neko_ui.dart';
import 'bookmarks_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'user_topics_screen.dart';
import '../api/friendly_error.dart';

/// 我的（个人中心）：Nekogram 的资料卡 + 分组列表
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with AutomaticKeepAliveClientMixin {
  UserProfile? _profile;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isLoggedIn) return;
    try {
      final p = await app.api.userProfile(app.user!.username);
      if (!mounted) return;
      setState(() {
        _profile = p;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _logout() async {
    final app = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定要退出当前账号吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await app.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;

    if (!app.isLoggedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('我的')),
        body: const EmptyView(
          text: '当前处于游客模式（未登录）\n可在设置中切换站点',
          icon: Icons.person_off_outlined,
        ),
      );
    }

    final user = app.user!;
    final p = _profile;
    final muted = scheme.onSurfaceVariant;
    final chevron = Icon(Icons.chevron_right, size: 18, color: muted);

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        actions: [
          IconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 20),
          children: [
            // 资料卡：Nekogram 的个人页头像 + 昵称 + 状态
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Column(
                children: [
                  UserAvatar(
                    avatarTemplate: user.avatarTemplate,
                    username: user.username,
                    size: 84,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    (user.name ?? '').isNotEmpty ? user.name! : user.username,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text('@${user.username}',
                      style: TextStyle(fontSize: 13, color: muted)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      _pill(
                        icon: Icons.verified_outlined,
                        label: user.admin ? '管理员' : '正式会员',
                        color: scheme.primary,
                      ),
                      _pill(
                        icon: Icons.mark_email_unread_outlined,
                        label: '${user.totalUnread} 未读',
                        color: muted,
                      ),
                    ],
                  ),
                  if (p != null && p.bioCooked.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: HtmlWidget(
                        p.bioCooked,
                        textStyle: TextStyle(fontSize: 13, height: 1.5, color: muted),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text('资料加载失败：$_error',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: muted)),
              ),
            NekoSection(
              title: '统计',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _stat('帖子', '${p?.postCount ?? '-'}'),
                      _stat('成就', '${p?.badgeCount ?? '-'}'),
                      _stat('主题', '${p?.topicCount ?? '-'}'),
                      _stat('注册于', p?.createdAt != null ? fullDate(p!.createdAt) : '-'),
                    ],
                  ),
                ),
              ],
            ),
            const CheckinCard(),
            NekoSection(
              title: '账号',
              children: [
                NekoTile(
                  leading: Icons.edit_outlined,
                  title: '编辑资料',
                  trailing: chevron,
                  onTap: () async {
                    final saved = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(builder: (_) => const ProfileEditScreen()),
                    );
                    if (saved == true) _load();
                  },
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.military_tech_outlined,
                  title: '我的成就',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BadgesScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.stars_outlined,
                  title: '积分记录',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PointsHistoryScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.apps_outlined,
                  title: '应用目录',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AppsScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.shield_outlined,
                  title: '账号安全',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SecurityScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.trending_up,
                  title: '升级进度',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const UpgradeProgressScreen()),
                  ),
                ),
              ],
            ),
            NekoSection(
              title: '我的内容',
              children: [
                NekoTile(
                  leading: Icons.article_outlined,
                  title: '我的主题',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => UserTopicsScreen(username: user.username),
                    ),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.bookmark_border,
                  title: '我的收藏',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BookmarksScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.search,
                  title: '搜索',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SearchScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.open_in_browser,
                  title: '在浏览器中打开主页',
                  trailing: chevron,
                  onTap: () => launchUrl(
                    Uri.parse('${AppState.baseUrl}/u/${user.username}'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ],
            ),
            NekoSection(
              title: '其他',
              children: [
                NekoTile(
                  leading: Icons.settings_outlined,
                  title: '设置',
                  trailing: chevron,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                ),
                const NekoDivider(),
                NekoTile(
                  leading: Icons.logout,
                  title: '退出登录',
                  titleColor: scheme.error,
                  leadingColor: scheme.error,
                  onTap: _logout,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Nekoloc v$kAppVersion · 第三方社区客户端',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill({required IconData icon, required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Text(label,
            style: TextStyle(
                fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
