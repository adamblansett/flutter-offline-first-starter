import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/sync/application/providers/sync_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Top banner that displays real-time synchronization state, pending count, and manual trigger button.
class SyncStatusBanner extends ConsumerWidget {
  const SyncStatusBanner({super.key, this.onViewConflicts});

  final VoidCallback? onViewConflicts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final diagnosticsAsync = ref.watch(syncDiagnosticsProvider);
    final pendingCountAsync = ref.watch(pendingCountProvider);
    final failedCountAsync = ref.watch(failedCountProvider);
    final conflictsAsync = ref.watch(unresolvedConflictsProvider);

    final diagnostics = diagnosticsAsync.value;
    final pendingCount = pendingCountAsync.value ?? 0;
    final failedCount = failedCountAsync.value ?? 0;
    final conflicts = conflictsAsync.value ?? [];

    final isSyncing = diagnostics?.isSyncing ?? false;

    Color bannerColor;
    IconData statusIcon;
    String statusText;

    if (conflicts.isNotEmpty) {
      bannerColor = Colors.amber.shade900;
      statusIcon = Icons.warning_amber_rounded;
      statusText = '${conflicts.length} conflict(s) detected';
    } else if (failedCount > 0) {
      bannerColor = Colors.deepOrange.shade800;
      statusIcon = Icons.error_outline_rounded;
      statusText = '$failedCount sync failure(s) - retrying';
    } else if (isSyncing) {
      bannerColor = Colors.blue.shade800;
      statusIcon = Icons.sync_rounded;
      statusText = 'Synchronizing changes...';
    } else if (pendingCount > 0) {
      bannerColor = Colors.indigo.shade800;
      statusIcon = Icons.cloud_upload_outlined;
      statusText = '$pendingCount change(s) waiting to sync';
    } else {
      bannerColor = Colors.teal.shade800;
      statusIcon = Icons.cloud_done_outlined;
      statusText = 'All changes saved & synced';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: bannerColor.withAlpha(30),
        border: Border(
          bottom: BorderSide(color: bannerColor.withAlpha(60), width: 1),
        ),
      ),
      child: Row(
        children: [
          if (isSyncing)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(statusIcon, color: bannerColor, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  statusText,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: bannerColor,
                  ),
                ),
                if (diagnostics?.lastSuccessfulSync != null)
                  Text(
                    'Last synced: ${_formatTime(diagnostics!.lastSuccessfulSync!)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (conflicts.isNotEmpty && onViewConflicts != null)
            TextButton.icon(
              onPressed: onViewConflicts,
              icon: const Icon(Icons.rule_folder_outlined, size: 16),
              label: const Text('Resolve'),
              style: TextButton.styleFrom(
                foregroundColor: bannerColor,
                visualDensity: VisualDensity.compact,
              ),
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Sync now',
            icon: isSyncing
                ? const SizedBox.shrink()
                : const Icon(Icons.refresh_rounded, size: 20),
            onPressed: isSyncing
                ? null
                : () {
                    ref.read(taskServiceProvider).synchronize();
                  },
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}
