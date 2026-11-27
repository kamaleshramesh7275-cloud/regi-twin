import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../sync/sync_manager.dart';

/// Persistent floating indicator mirroring frontend OfflineIndicator.tsx.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncManagerProvider);

    if (status.isOnline && status.pendingCount == 0 && !status.justSynced) {
      return const SizedBox.shrink();
    }

    if (!status.isOnline) {
      return _BannerPill(
        color: AppColors.amber,
        icon: Icons.wifi_off_rounded,
        label: 'Offline Mode — Changes Cached Locally',
        badge: status.pendingCount > 0 ? '${status.pendingCount} queued' : null,
      );
    }

    if (status.justSynced) {
      return const _BannerPill(
        color: AppColors.emerald,
        icon: Icons.check_circle_rounded,
        label: 'Offline changes synced successfully!',
      );
    }

    return GestureDetector(
      onTap: () => ref.read(syncManagerProvider.notifier).flushQueue(),
      child: _BannerPill(
        color: AppColors.cyan,
        icon: status.isSyncing ? Icons.sync_rounded : Icons.cloud_upload_rounded,
        label: status.isSyncing
            ? 'Syncing queued records...'
            : 'Sync ${status.pendingCount} offline records',
      ),
    );
  }
}

class _BannerPill extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final String? badge;

  const _BannerPill({
    required this.color,
    required this.icon,
    required this.label,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.45)),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 12),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  badge!,
                  style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
