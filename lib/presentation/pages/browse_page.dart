import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/file_categories.dart';
import '../../core/formatters.dart';
import '../../core/recent_files_service.dart';
import '../../core/storage_service.dart';
import '../../core/refresh_bus.dart';
import '../../domain/entities/file_item.dart';
import '../../domain/repositories/file_repository.dart';
import '../../injection_container.dart';
import '../widgets/file_thumbnail.dart';
import 'category_files_page.dart';
import 'clean_page.dart';
import 'file_browser_page.dart';
import 'global_search_page.dart';
import 'recent_files_page.dart';
import 'share_page.dart';

class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key});

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> with WidgetsBindingObserver {
  static const _nativeChannel = MethodChannel('files_image/native');
  final storageService = StorageService();
  final recentService = RecentFilesService();
  final repository = getIt<FileRepository>();

  List<StorageVolumeInfo> volumes = [];
  List<RecentFileEntry> recentFiles = [];
  Map<String, int> categorySizes = {};
  bool loadingVolumes = true;
  bool loadingRecent = true;
  bool scanningCategories = false;
  String? categoryError;
  bool _refreshingVolumes = false;
  int _volumeRefreshVersion = 0;

  List<StorageVolumeInfo> get accessibleVolumes => volumes.where((volume) {
    if (!volume.mounted) return false;
    return (volume.isPrimary || volume.isRemovable) && volume.hasFileAccess;
  }).toList();

  @override
  void initState() {
    super.initState();
    refreshRecent();
    refreshVolumes();
    WidgetsBinding.instance.addObserver(this);
    StorageService.volumeChanges.addListener(refreshVolumes);
    RefreshBus.changes.addListener(refreshRecent);
    RefreshBus.changes.addListener(refreshVolumes);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    StorageService.volumeChanges.removeListener(refreshVolumes);
    RefreshBus.changes.removeListener(refreshRecent);
    RefreshBus.changes.removeListener(refreshVolumes);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refreshRecent();
      refreshVolumes();
    }
  }

  Future<void> refreshRecent() async {
    final value = await recentService.getAll();
    if (!mounted) return;
    setState(() {
      recentFiles = value;
      loadingRecent = false;
    });
  }

  Future<void> refreshVolumes() async {
    if (_refreshingVolumes) return;
    _refreshingVolumes = true;
    final version = ++_volumeRefreshVersion;
    final value = await storageService.getStorageVolumes();
    if (!mounted) return;
    if (!mounted || version != _volumeRefreshVersion) {
      _refreshingVolumes = false;
      return;
    }
    setState(() {
      volumes = value;
      loadingVolumes = false;
    });
    _refreshingVolumes = false;
    await loadCategorySizes(value);
  }

  Future<void> loadCategorySizes(List<StorageVolumeInfo> currentVolumes) async {
    if (scanningCategories) return;
    final accessible = currentVolumes.where((volume) {
      if (!volume.mounted) return false;
      return (volume.isPrimary || volume.isRemovable) && volume.hasFileAccess;
    }).toList();
    if (accessible.isEmpty) {
      if (mounted) {
        setState(() {
          categorySizes = {};
          scanningCategories = false;
          categoryError = null;
        });
      }
      return;
    }

    setState(() {
      scanningCategories = true;
      categoryError = null;
    });
    final totals = {for (final category in fileCategories) category.name: 0};
    try {
      for (final volume in accessible) {
        final root = volume.rootReference;
        if (root == null) continue;
        await for (final item in repository.listRecursively(root)) {
          for (final category in fileCategories) {
            if (category.includes(item)) {
              totals[category.name] = totals[category.name]! + item.size;
            }
          }
        }
      }
      if (mounted) {
        setState(() {
          categorySizes = totals;
          scanningCategories = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          categorySizes = {};
          categoryError = 'Could not read all accessible folders: $error';
          scanningCategories = false;
        });
      }
    }
  }

  Future<void> openVolume(StorageVolumeInfo volume) async {
    if (!volume.mounted) {
      _showMessage('This storage volume is unavailable.');
      return;
    }
    var selected = volume;
    if (volume.isRemovable &&
        volume.androidApiLevel >= 24 &&
        !volume.directAccess &&
        volume.treeUri == null) {
      final granted = await storageService.requestStorageAccess(volume.id);
      if (!mounted) return;
      await refreshVolumes();
      if (!mounted) return;
      if (granted == null) {
        _showMessage(
          'SD card access was not granted. Choose the SD card root to browse and transfer files.',
        );
        return;
      }
      selected =
          volumes.where((candidate) => candidate.id == volume.id).firstOrNull ??
          volume;
    } else if ((volume.isPrimary ||
            (volume.isRemovable && volume.androidApiLevel < 24)) &&
        !volume.directAccess) {
      final permission = volume.androidApiLevel >= 30
          ? await Permission.manageExternalStorage.request()
          : await Permission.storage.request();
      if (!mounted) return;
      if (!permission.isGranted) {
        _showMessage('Allow storage access to browse this volume.');
        return;
      }
      await refreshVolumes();
      if (!mounted) return;
      selected =
          volumes.where((candidate) => candidate.id == volume.id).firstOrNull ??
          volume;
    }

    final root = selected.rootReference;
    if (root == null) {
      _showMessage('No accessible root is available for this storage.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FileBrowserPage(
          repository: repository,
          initialPath: root,
          volume: selected,
          volumes: volumes,
        ),
      ),
    );
  }

  Future<void> openCategory(FileCategory category) async {
    final accessible = accessibleVolumes;
    if (accessible.isEmpty) {
      _showMessage(
        'Open a storage card and grant access before browsing categories.',
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryFilesPage(
          category: category,
          repository: repository,
          volumes: accessible,
        ),
      ),
    );
  }

  void openSearch([String initialQuery = '']) {
    final roots = accessibleVolumes
        .map((volume) => volume.rootReference)
        .whereType<String>()
        .toList();
    if (roots.isEmpty) {
      _showMessage('No storage locations are currently accessible.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GlobalSearchPage(
          repository: repository,
          rootPath: roots.first,
          rootPaths: roots,
          volumes: accessibleVolumes,
          initialQuery: initialQuery,
        ),
      ),
    );
  }

  Future<void> openRecent(RecentFileEntry entry) async {
    try {
      if (entry.path.startsWith('content://')) {
        await _nativeChannel.invokeMethod<void>('openSafDocument', {
          'uri': entry.path,
        });
      } else {
        await OpenFilex.open(entry.path);
      }
      await recentService.record(
        RecentFileEntry(
          path: entry.path,
          name: entry.name,
          storageId: entry.storageId,
          storageName: entry.storageName,
          openedAt: DateTime.now(),
        ),
      );
      await refreshRecent();
    } catch (error) {
      if (mounted) _showMessage('Could not open this file: $error');
    }
  }

  Future<FileItem> _toFileItem(RecentFileEntry entry) async {
    var size = 0;
    var modified = entry.openedAt;
    if (!entry.path.startsWith('content://')) {
      final stat = await File(entry.path).stat();
      size = stat.size;
      modified = stat.modified;
    }
    return FileItem(
      path: entry.path,
      name: entry.name,
      isDirectory: false,
      size: size,
      modified: modified,
      storageId: entry.storageId,
      storageName: entry.storageName,
    );
  }

  Future<void> _recentOperation(RecentFileEntry entry, String action) async {
    try {
      if (action == 'open') {
        await openRecent(entry);
        return;
      }
      final item = await _toFileItem(entry);
      if (!mounted) return;
      switch (action) {
        case 'share':
          if (entry.path.startsWith('content://')) {
            await _nativeChannel.invokeMethod<void>('shareSafDocument', {
              'uri': entry.path,
            });
          } else {
            await SharePlus.instance.share(
              ShareParams(files: [XFile(entry.path)]),
            );
          }
        case 'rename':
          final name = await _promptText('Rename', initial: entry.name);
          if (name == null || name.isEmpty) return;
          await repository.rename(item, name);
          await recentService.remove(entry.path);
          if (!entry.path.startsWith('content://')) {
            await recentService.record(
              RecentFileEntry(
                path: _renamedPath(entry.path, name),
                name: name,
                storageId: entry.storageId,
                storageName: entry.storageName,
                openedAt: entry.openedAt,
              ),
            );
          }
          await refreshRecent();
        case 'delete':
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Delete permanently?'),
              content: Text(entry.name),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Delete'),
                ),
              ],
            ),
          );
          if (confirmed == true) {
            await repository.delete(item);
            await recentService.remove(entry.path);
            await refreshRecent();
          }
        case 'copy':
        case 'move':
          final hasDestination = volumes.any(
            (volume) =>
                volume.mounted &&
                (volume.hasFileAccess || volume.isPrimary) &&
                (volume.treeUri != null || volume.path != null),
          );
          if (!hasDestination) {
            _showMessage('No storage destination is available.');
            return;
          }
          final destination = await showDialog<String>(
            context: context,
            builder: (_) => DestinationFolderDialog(
              key: ValueKey('${entry.path}:$action'),
              repository: repository,
              volumes: volumes,
            ),
          );
          if (destination == null) return;
          if (action == 'copy') {
            await repository.copy(item, destination);
          } else {
            await repository.move(item, destination);
            await recentService.remove(entry.path);
            await refreshRecent();
          }
        case 'details':
          await showModalBottomSheet<void>(
            context: context,
            builder: (_) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      entry.path.startsWith('content://')
                          ? 'Size: unavailable for this SAF entry'
                          : 'Size: ${formatBytes(item.size)}',
                    ),
                    Text('Storage: ${entry.storageName}'),
                    const SizedBox(height: 8),
                    SelectableText(entry.path),
                  ],
                ),
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) _showMessage('File operation failed: $error');
    }
  }

  String _renamedPath(String path, String name) {
    final separator = path.lastIndexOf('/');
    final windowsSeparator = path.lastIndexOf('\\');
    final index = separator > windowsSeparator ? separator : windowsSeparator;
    return '${path.substring(0, index + 1)}$name';
  }

  Future<String?> _promptText(String title, {String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _recentParent(RecentFileEntry entry) {
    if (entry.path.startsWith('content://')) {
      return entry.name.contains('.')
          ? entry.name.split('.').last.toUpperCase()
          : entry.storageName;
    }
    final path = entry.path.replaceAll('\\', '/');
    final segments = path.split('/').where((part) => part.isNotEmpty).toList();
    return segments.length > 1
        ? segments[segments.length - 2]
        : entry.storageName;
  }

  // main menu
  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: Drawer(
      child: SafeArea(
        child: Column(
          children: [
            const DrawerHeader(
              child: Center(
                child: Text(
                  'Files',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('Clean up'),
              onTap: () {
                Navigator.pop(context);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const CleanPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () {
                Navigator.pop(context);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SharePage()),
                );
              },
            ),
          ],
        ),
      ),
    ),
    appBar: AppBar(
      toolbarHeight: 68,
      leading: Builder(
        builder: (context) => IconButton(
          tooltip: 'Menu',
          onPressed: () => Scaffold.of(context).openDrawer(),
          icon: const Icon(Icons.menu),
        ),
      ),
      titleSpacing: 0,
      title: TextField(
        textInputAction: TextInputAction.search,
        onSubmitted: openSearch,
        decoration: const InputDecoration(
          hintText: 'Search files',
          border: InputBorder.none,
          isDense: true,
        ),
      ),
      actions: [
        IconButton(
          tooltip: 'Search',
          onPressed: () => openSearch(),
          icon: const Icon(Icons.search),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: () async {
        await refreshRecent();
        await refreshVolumes();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _sectionHeader(
            context,
            'Recent',
            action: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const RecentFilesPage(),
                ),
              ),
              child: const Text('See all'),
            ),
          ),
          const SizedBox(height: 8),
          if (loadingRecent)
            const SizedBox(
              height: 140,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (recentFiles.isEmpty)
            const _EmptySection(
              icon: Icons.history,
              message: 'Files you open will appear here',
            )
          else
            SizedBox(
              height: 164,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: recentFiles.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final entry = recentFiles[index];
                  return _RecentCard(
                    entry: entry,
                    parent: _recentParent(entry),
                    onTap: () => openRecent(entry),
                    onAction: (action) => _recentOperation(entry, action),
                  );
                },
              ),
            ),
          const SizedBox(height: 18),
          _sectionHeader(context, 'Categories'),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: fileCategories.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.45,
            ),
            itemBuilder: (context, index) {
              final category = fileCategories[index];
              final size = categorySizes[category.name];
              final subtitle = scanningCategories
                  ? 'Calculating…'
                  : categoryError != null
                  ? 'Unavailable'
                  : size == null
                  ? 'Grant storage access'
                  : formatBytes(size);
              return Card(
                elevation: 0,
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: InkWell(
                  onTap: () => openCategory(category),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(category.icon, size: 23),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                category.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          if (categoryError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                categoryError!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 18),
          _sectionHeader(context, 'Collections'),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: const ListTile(
              leading: Icon(Icons.star_outline),
              title: Text('Starred'),
              subtitle: Text('Starred files are not available yet'),
              enabled: false,
            ),
          ),
          const SizedBox(height: 18),
          _sectionHeader(context, 'Storage'),
          const SizedBox(height: 8),
          if (loadingVolumes)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(),
              ),
            )
          else
            Builder(
              builder: (context) {
                final actualVolumes = volumes
                    .where((volume) => volume.isPrimary || volume.isRemovable)
                    .toList();
                if (actualVolumes.isEmpty) {
                  return const _EmptySection(
                    icon: Icons.storage_outlined,
                    message: 'No storage volumes detected',
                  );
                }
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: actualVolumes.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.55,
                  ),
                  itemBuilder: (context, index) {
                    final volume = actualVolumes[index];
                    return _StorageSummaryCard(
                      volume: volume,
                      onTap: () => openVolume(volume),
                    );
                  },
                );
              },
            ),
        ],
      ),
    ),
  );
}

Widget _sectionHeader(BuildContext context, String title, {Widget? action}) =>
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (action != null) action,
      ],
    );

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.entry,
    required this.parent,
    required this.onTap,
    required this.onAction,
  });

  final RecentFileEntry entry;
  final String parent;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 124,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FileThumbnail(
                path: entry.path,
                name: entry.name,
                cacheWidth: 384,
                iconSize: 36,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                    stops: [0.35, 1],
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 28,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      parent,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                right: 0,
                bottom: 48,
                child: PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, color: Colors.white),
                  onSelected: onAction,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'open', child: Text('Open')),
                    PopupMenuItem(value: 'share', child: Text('Share')),
                    PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(value: 'copy', child: Text('Copy')),
                    PopupMenuItem(value: 'move', child: Text('Move')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                    PopupMenuItem(value: 'details', child: Text('Details')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StorageSummaryCard extends StatelessWidget {
  const _StorageSummaryCard({required this.volume, required this.onTap});

  final StorageVolumeInfo volume;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasCapacity = volume.hasCapacity;
    final progress = hasCapacity
        ? (volume.used / volume.total).clamp(0.0, 1.0)
        : 0.0;
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    volume.isPrimary
                        ? Icons.phone_android_outlined
                        : Icons.sd_storage_outlined,
                    size: 20,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      volume.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              if (hasCapacity) ...[
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 6),
                Text(
                  '${formatBytes(volume.used)} used · ${formatBytes(volume.available)} free',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
                Text(
                  '${formatBytes(volume.total)} total',
                  style: theme.textTheme.labelSmall,
                ),
              ] else
                Text(
                  volume.mounted ? 'Capacity unavailable' : 'Unavailable',
                  style: theme.textTheme.labelSmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptySection extends StatelessWidget {
  const _EmptySection({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    height: 72,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        Icon(icon),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ],
    ),
  );
}
