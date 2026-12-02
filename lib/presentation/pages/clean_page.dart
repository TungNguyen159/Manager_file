import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/storage_service.dart';
import '../../domain/repositories/file_repository.dart';
import '../../injection_container.dart';
import '../widgets/storage_volume_card.dart';
import 'file_browser_page.dart';

class CleanPage extends StatefulWidget {
  const CleanPage({super.key});

  @override
  State<CleanPage> createState() => _CleanPageState();
}

class _CleanPageState extends State<CleanPage> with WidgetsBindingObserver {
  final storageService = StorageService();
  List<StorageVolumeInfo> volumes = [];
  bool loadingVolumes = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StorageService.volumeChanges.addListener(refreshVolumes);
    refreshVolumes();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    StorageService.volumeChanges.removeListener(refreshVolumes);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshVolumes();
  }

  Future<void> refreshVolumes() async {
    final result = await storageService.getStorageVolumes();
    if (mounted) {
      setState(() {
        volumes = result;
        loadingVolumes = false;
      });
    }
  }

  Future<void> openVolume(StorageVolumeInfo volume) async {
    if (!volume.mounted) return;
    var selected = volume;
    if (volume.isRemovable &&
        volume.androidApiLevel >= 24 &&
        !volume.directAccess &&
        volume.treeUri == null) {
      final granted = await storageService.requestStorageAccess(volume.id);
      if (!mounted) return;
      await refreshVolumes();
      if (!mounted) return;
      if (granted == null) return;
      selected =
          volumes.where((entry) => entry.id == volume.id).firstOrNull ?? volume;
    } else if ((volume.isPrimary ||
            (volume.isRemovable && volume.androidApiLevel < 24)) &&
        !volume.directAccess) {
      final permission = volume.androidApiLevel >= 30
          ? await Permission.manageExternalStorage.request()
          : await Permission.storage.request();
      if (!mounted) return;
      if (!permission.isGranted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Allow storage access to browse this volume.'),
          ),
        );
        return;
      }
      await refreshVolumes();
      if (!mounted) return;
      selected =
          volumes.where((entry) => entry.id == volume.id).firstOrNull ?? volume;
    }
    final root = selected.rootReference;
    if (root == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FileBrowserPage(
          repository: getIt<FileRepository>(),
          initialPath: root,
          volume: selected,
          volumes: volumes,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Clean'), centerTitle: false),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Storage',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          if (loadingVolumes)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            ...volumes
                .where((volume) => volume.isPrimary || volume.isRemovable)
                .map(
                  (volume) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: StorageVolumeCard(
                      volume: volume,
                      onTap: () => openVolume(volume),
                    ),
                  ),
                ),
            if (!volumes.any((volume) => volume.isRemovable))
              const _NoRemovableStorageCard(),
          ],
          const SizedBox(height: 18),
          const Text(
            'Review and clean',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          const _SuggestionTile(
            icon: Icons.warning_amber_rounded,
            color: Colors.orange,
            title: 'Large files',
            subtitle: 'Find files that use significant storage',
          ),
          const _SuggestionTile(
            icon: Icons.copy_all_outlined,
            color: Colors.blue,
            title: 'Duplicate files',
            subtitle: 'Review possible duplicates before deleting',
          ),
          const _SuggestionTile(
            icon: Icons.download_outlined,
            color: Colors.teal,
            title: 'Old downloads',
            subtitle: 'Review files you have not opened recently',
          ),
          const _SuggestionTile(
            icon: Icons.photo_library_outlined,
            color: Colors.purple,
            title: 'Screenshots',
            subtitle: 'Manage screenshots and large media',
          ),
        ],
      ),
    );
  }
}

class _NoRemovableStorageCard extends StatelessWidget {
  const _NoRemovableStorageCard();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(16),
    ),
    child: const Row(
      children: [
        Icon(Icons.sd_storage_outlined),
        SizedBox(width: 12),
        Expanded(child: Text('No MicroSD card detected')),
      ],
    ),
  );
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: .12),
        foregroundColor: color,
        child: Icon(icon),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
    ),
  );
}
