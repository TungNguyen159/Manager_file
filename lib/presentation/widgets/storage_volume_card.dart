import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../core/storage_service.dart';

class StorageVolumeCard extends StatelessWidget {
  const StorageVolumeCard({super.key, required this.volume, this.onTap});

  final StorageVolumeInfo volume;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = volume.isPrimary
        ? Icons.phone_android
        : Icons.sd_storage_outlined;
    final status = !volume.mounted
        ? 'Unavailable'
        : volume.isRemovable &&
              volume.androidApiLevel >= 24 &&
              !volume.directAccess &&
              volume.treeUri == null
        ? 'Tap to grant card access'
        : volume.hasFileAccess
        ? 'Ready to browse'
        : 'Tap to grant access';
    final progress = volume.hasCapacity
        ? (volume.used / volume.total).clamp(0.0, 1.0)
        : 0.0;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: Icon(icon),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          volume.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(status, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 14),
              if (volume.hasCapacity) ...[
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 8),
                Text(
                  '${formatBytes(volume.used)} used of ${formatBytes(volume.total)}',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatBytes(volume.available)} available · ${(progress * 100).round()}%',
                  style: theme.textTheme.bodySmall,
                ),
              ] else
                Text(
                  volume.mounted ? 'Capacity unavailable' : volume.state,
                  style: theme.textTheme.bodyMedium,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
