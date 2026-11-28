import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

class CommunityScreen extends ConsumerStatefulWidget {
  const CommunityScreen({super.key});

  @override
  ConsumerState<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends ConsumerState<CommunityScreen> {
  List<dynamic> _posts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();
    final cached = await api.readLocalCache<List<dynamic>>('community_posts_30');
    if (mounted && cached != null) {
      setState(() {
        _posts = cached;
        _loading = false;
      });
    } else if (_posts.isEmpty && mounted) {
      setState(() => _loading = true);
    }
    try {
      final res = await api.getCommunityPosts().catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _posts = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _newPost() async {
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Community Post'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: 8),
            TextField(controller: contentCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Content')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final user = ref.read(authProvider).user;
              await ref.read(apiClientProvider).createCommunityPost(user?.uid ?? 'test-user', {
                'author_name': user?.displayName ?? 'Athlete',
                'group_name': 'ACL Reconstruction Support',
                'title': titleCtrl.text.trim(),
                'content': contentCtrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _load();
            },
            child: const Text('Post'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Community Support', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            IconButton.filled(onPressed: _newPost, icon: const Icon(Icons.add)),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_posts.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No posts yet. Start a discussion!')))
        else
          for (final p in _posts)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text((p as Map)['title']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${p['author_name']} · ${p['group_name']}\n${p['content']}'),
                trailing: TextButton.icon(
                  onPressed: () async {
                    await ref.read(apiClientProvider).likeCommunityPost(p['id'].toString());
                    await _load();
                  },
                  icon: const Icon(Icons.favorite_border, size: 16),
                  label: Text('${p['likes'] ?? 0}'),
                ),
              ),
            ),
      ],
    );
  }
}

class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends ConsumerState<LeaderboardScreen> {
  List<dynamic> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();
    final cached = await api.readLocalCache<List<dynamic>>('leaderboard_$uid');
    if (mounted && cached != null) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    }
    try {
      final res = await api.getLeaderboard(userId: uid).catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _items = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(authProvider).user?.uid ?? 'test-user';
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Peer Benchmarking', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_items.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No benchmark entries available offline.')))
          else
            for (var i = 0; i < _items.length; i++)
              Builder(
                builder: (_) {
                  final row = _items[i] as Map;
                  final isMe = row['is_current_user'] == true || row['user_id'] == uid;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    color: isMe ? AppColors.cyan.withValues(alpha: 0.14) : null,
                    child: ListTile(
                      leading: Text('#${i + 1}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: AppColors.cyan)),
                      title: Text(
                        '${row['username'] ?? 'Athlete'}${isMe ? ' (You)' : ''}',
                        style: TextStyle(fontWeight: isMe ? FontWeight.w900 : FontWeight.w600),
                      ),
                      trailing: Text('${row['score'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                    ),
                  );
                },
              ),
        ],
      ),
    );
  }
}

class AchievementsScreen extends ConsumerStatefulWidget {
  const AchievementsScreen({super.key});

  @override
  ConsumerState<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends ConsumerState<AchievementsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();
    final cached = await api.readLocalCache<List<dynamic>>('achievements_$uid');
    if (mounted && cached != null) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    }
    try {
      final res = await api.getAchievements(uid).catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _items = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Trophy Room', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_items.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('Complete a scan or connect to the backend to load trophies.')))
          else
            for (final a in _items)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Icon(
                    Icons.emoji_events_rounded,
                    color: (a as Map)['unlocked'] == true ? AppColors.amber : AppColors.textMuted,
                  ),
                  title: Text(a['title']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(a['desc']?.toString() ?? ''),
                  trailing: Text(a['unlocked'] == true ? 'Unlocked' : '${a['progress']}/${a['target']}'),
                ),
              ),
        ],
      ),
    );
  }
}

class WikiScreen extends StatefulWidget {
  const WikiScreen({super.key});

  @override
  State<WikiScreen> createState() => _WikiScreenState();
}

class _WikiScreenState extends State<WikiScreen> {
  String _query = '';

  static const _articles = [
    (
      'The Anatomy of the Knee',
      'Anatomy · 5 min',
      'Understanding patellofemoral tracking, ACL stability, and quadriceps eccentric control.',
      'The knee functions as a modified hinge joint heavily influenced by proximal hip abductors (gluteus medius) and distal ankle dorsiflexion. Dynamic valgus (>15° inward collapse) spikes tensile load on the anterior cruciate ligament (ACL) and elevates patellofemoral contact stress. Targeted eccentric quad deceleration (3x10 slow step-downs) paired with gluteus medius activation restores frontal-plane tracking.'
    ),
    (
      'ACL Reconstruction: What to Expect',
      'Surgery · 12 min',
      'Phased return-to-sport timeline from graft protection to plyometrics.',
      'Phase 1 (Weeks 0–4) focuses on full terminal knee extension, swelling reduction, and quadriceps isometric recruitment. Phase 2 (Weeks 5–12) restores closed-chain squat symmetry and single-leg proprioception. Phase 3 (Months 4–6+) introduces hop testing and deceleration only after Limb Symmetry Index (LSI) exceeds 85% with zero dynamic valgus collapse.'
    ),
    (
      'Understanding Force Asymmetry',
      'Biomechanics · 8 min',
      'Why bilateral COM shifts >15% elevate contralateral injury risk.',
      'Compensatory center-of-mass unloading shifts joint impulse onto the healthy contralateral knee and lumbar erectors. When COP shifts exceed 15% of stance base width, contralateral ACL shear rises steeply during fatigue. Unilateral hypertrophy (split squats, single-leg RDLs) and visual biofeedback re-center symmetry above 90%.'
    ),
    (
      'Phase 3: Return to Running Protocol',
      'Rehab Phases · 10 min',
      'Criteria-based progression using limb symmetry index and ACWR monitoring.',
      'Keeping Acute-to-Chronic Workload Ratio (ACWR) inside the 0.8–1.3 sweet spot minimizes overuse tendinopathy spikes. Combine 48h protein recovery (>1.6 g/kg/day) with 7–9 hours of sleep to keep tissue remodeling capacity above mechanical strain.'
    ),
  ];

  void _openArticle(BuildContext context, (String, String, String, String) art) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(art.$2, style: const TextStyle(fontSize: 12, color: AppColors.cyan, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(art.$1, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 12),
            Text(art.$4, style: const TextStyle(fontSize: 14, height: 1.55, color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _articles.where((a) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return a.$1.toLowerCase().contains(q) || a.$3.toLowerCase().contains(q) || a.$4.toLowerCase().contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Biomechanics & Rehab Wiki', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        TextField(
          onChanged: (v) => setState(() => _query = v.trim()),
          decoration: const InputDecoration(hintText: 'Search anatomy, ACL, ACWR...', prefixIcon: Icon(Icons.search_rounded)),
        ),
        const SizedBox(height: 12),
        for (final art in visible)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              title: Text(art.$1, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('${art.$2}\n${art.$3}'),
              trailing: const Icon(Icons.menu_book_rounded, color: AppColors.cyan, size: 20),
              isThreeLine: true,
              onTap: () => _openArticle(context, art),
            ),
          ),
      ],
    );
  }
}
