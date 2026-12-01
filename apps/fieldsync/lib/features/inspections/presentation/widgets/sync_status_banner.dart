import 'package:flutter/material.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/platform/device_telemetry_channel.dart';

/// Displays live native telemetry, outbox queue counts, Wi-Fi-only policy
/// toggle, manual sync trigger, and actionable dead-letter retry cards.
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({
    required this.wifiOnlySync,
    required this.deadLetters,
    required this.onSyncNow,
    required this.onWifiOnlyChanged,
    required this.onRetryDeadLetter,
    this.syncStatus,
    this.telemetry,
    super.key,
  });

  final SyncEngineStatus? syncStatus;
  final DeviceTelemetrySnapshot? telemetry;
  final bool wifiOnlySync;
  final List<SyncMutation> deadLetters;
  final VoidCallback onSyncNow;
  final ValueChanged<bool> onWifiOnlyChanged;
  final ValueChanged<String> onRetryDeadLetter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSyncing = syncStatus?.isSyncing ?? false;
    final pendingCount = syncStatus?.pendingCount ?? 0;
    final failedCount = syncStatus?.failedCount ?? 0;

    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: <Widget>[
                _buildNetworkChip(theme),
                if (telemetry != null) _buildBatteryChip(theme, telemetry!),
                Chip(
                  label: Text(
                    isSyncing
                        ? 'Syncing...'
                        : 'Pending: $pendingCount  Retry: $failedCount',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Switch(value: wifiOnlySync, onChanged: onWifiOnlyChanged),
                      const Flexible(child: Text('Wi-Fi Only')),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: isSyncing ? null : onSyncNow,
                  icon: isSyncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: const Text('Sync Now'),
                ),
              ],
            ),
            if (deadLetters.isNotEmpty) ...<Widget>[
              const Divider(height: 20),
              Text(
                'Dead-Letter Queue (${deadLetters.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              for (final mutation in deadLetters)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.error_outline,
                    color: theme.colorScheme.error,
                  ),
                  title: Text('Entity ${mutation.entityId}'),
                  subtitle: Text(mutation.lastError ?? 'Permanent sync error'),
                  trailing: TextButton(
                    onPressed: () => onRetryDeadLetter(mutation.id),
                    child: const Text('Retry'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkChip(ThemeData theme) {
    final snapshot = telemetry;
    if (snapshot == null) {
      return const Chip(
        avatar: Icon(Icons.sensors_off, size: 16),
        label: Text('Telemetry Pending'),
      );
    }
    if (!snapshot.isConnected) {
      return Chip(
        avatar: Icon(Icons.cloud_off, size: 16, color: theme.colorScheme.error),
        label: const Text('Offline'),
      );
    }
    final label = switch (snapshot.networkType) {
      NetworkType.wifi => 'Wi-Fi',
      NetworkType.cellular =>
        snapshot.isMetered ? 'Cellular (Metered)' : 'Cellular',
      NetworkType.none => 'Offline',
    };
    final icon = snapshot.networkType == NetworkType.wifi
        ? Icons.wifi
        : Icons.cell_tower;
    return Chip(avatar: Icon(icon, size: 16), label: Text(label));
  }

  Widget _buildBatteryChip(ThemeData theme, DeviceTelemetrySnapshot snapshot) {
    return Chip(
      avatar: Icon(
        snapshot.isLowBattery ? Icons.battery_alert : Icons.battery_std,
        size: 16,
        color: snapshot.isLowBattery ? theme.colorScheme.error : null,
      ),
      label: Text(
        snapshot.isLowBattery
            ? '${snapshot.batteryLevel}% (Low)'
            : '${snapshot.batteryLevel}%',
      ),
    );
  }
}
