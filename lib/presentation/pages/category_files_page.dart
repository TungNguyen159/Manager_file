import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/file_categories.dart';
import '../../core/formatters.dart';
import '../../core/storage_service.dart';
import '../../core/refresh_bus.dart';
import '../../domain/entities/file_item.dart';
import '../../domain/repositories/file_repository.dart';
import '../../injection_container.dart';
import '../../domain/repositories/image_repository.dart';
import '../widgets/file_thumbnail.dart';
import '../widgets/image_gallery_grid.dart';

class CategoryFilesPage extends StatefulWidget {
  const CategoryFilesPage({
    super.key,
    required this.category,
    required this.repository,
    required this.volumes,
  });

  final FileCategory category;
  final FileRepository repository;
  final List<StorageVolumeInfo> volumes;

  @override
  State<CategoryFilesPage> createState() => _CategoryFilesPageState();
}

class _CategoryFilesPageState extends State<CategoryFilesPage>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('files_image/native');
  List<FileItem> files = [];
  bool loading = true;
  String? error;
  final Set<String> selectedPaths = <String>{};
  bool selectingImages = false;
  bool refreshing = false;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StorageService.volumeChanges.addListener(load);
    RefreshBus.changes.addListener(load);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    StorageService.volumeChanges.removeListener(load);
    RefreshBus.changes.removeListener(load);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  Future<void> load() async {
    if (refreshing) return;
    refreshing = true;
    final version = ++_loadVersion;
    if (mounted) {
      setState(() {
        if (files.isEmpty) loading = true;
        error = null;
      });
    }
    final roots = widget.volumes.where((volume) {
      return volume.mounted &&
          (volume.isPrimary || volume.isRemovable) &&
          volume.hasFileAccess;
    }).toList();

    try {
      final matches = <FileItem>[];
      if (widget.category.name == 'Images') {
        final imageRepository = getIt<ImageRepository>();
        final permitted = await imageRepository.requestPermission();
        if (!permitted) {
          if (mounted) {
            setState(() {
              error = 'Photo access is needed to show Images.';
              loading = false;
              refreshing = false;
            });
          }
          return;
        }
        final images = await imageRepository.getImages();
        matches.addAll(
          images.map(
            (image) => FileItem(
              path: image.path,
              name: image.name,
              isDirectory: false,
              size: image.size,
              modified: image.modified,
              storageId: widget.volumes
                  .where((volume) {
                    final root = volume.rootReference;
                    return root != null &&
                        (image.path == root || image.path.startsWith('$root/'));
                  })
                  .firstOrNull
                  ?.id,
              storageName: widget.volumes
                  .where((volume) {
                    final root = volume.rootReference;
                    return root != null &&
                        (image.path == root || image.path.startsWith('$root/'));
                  })
                  .firstOrNull
                  ?.name,
            ),
          ),
        );
      } else {
        for (final volume in roots) {
          final root = volume.rootReference;
          if (root == null) continue;
          await for (final file in widget.repository.listRecursively(root)) {
            if (widget.category.includes(file)) {
              matches.add(file.withStorage(volume.id, volume.name));
            }
          }
        }
      }
      matches.sort((a, b) => b.modified.compareTo(a.modified));
      if (mounted && version == _loadVersion) {
        setState(() {
          files = matches;
          loading = false;
          refreshing = false;
        });
      }
    } catch (exception) {
      if (mounted && version == _loadVersion) {
        setState(() {
          error = 'Could not read accessible storage: $exception';
          loading = false;
          refreshing = false;
        });
      }
    }
  }

  Future<void> deleteSelectedImages() async {
    final selected = files
        .where((item) => selectedPaths.contains(item.path))
        .toList();
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete selected images?'),
        content: Text(
          '${selected.length} selected image${selected.length == 1 ? '' : 's'} will be permanently deleted.',
        ),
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
    if (confirmed != true) return;

    var deletedCount = 0;
    String? failure;
    for (final item in selected) {
      try {
        await widget.repository.delete(item);
        RefreshBus.notify(scope: 'category');
        deletedCount++;
      } on PlatformException catch (error) {
        failure = error.message ?? 'Could not delete the selected images.';
        break;
      } catch (_) {
        failure = 'Could not delete the selected images.';
        break;
      }
    }
    RefreshBus.notify(scope: 'category');
    await load();
    if (mounted) {
      setState(() {
        selectedPaths.clear();
        selectingImages = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failure ??
                '$deletedCount image${deletedCount == 1 ? '' : 's'} deleted',
          ),
        ),
      );
    }
  }

  Future<void> open(FileItem item) async {
    try {
      if (item.path.startsWith('content://')) {
        await _channel.invokeMethod<void>('openSafDocument', {
          'uri': item.path,
        });
      } else {
        await OpenFilex.open(item.path);
      }
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open this file: $exception')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: selectingImages
          ? Text('${selectedPaths.length} selected')
          : Text(widget.category.name),
      actions: selectingImages
          ? [
              IconButton(
                tooltip: 'Select all',
                onPressed: () => setState(() {
                  selectedPaths
                    ..clear()
                    ..addAll(files.map((item) => item.path));
                }),
                icon: const Icon(Icons.select_all),
              ),
              IconButton(
                tooltip: 'Delete selected',
                onPressed: selectedPaths.isEmpty ? null : deleteSelectedImages,
                icon: const Icon(Icons.delete_outline),
              ),
              IconButton(
                tooltip: 'Cancel selection',
                onPressed: () => setState(() {
                  selectedPaths.clear();
                  selectingImages = false;
                }),
                icon: const Icon(Icons.close),
              ),
            ]
          : [IconButton(onPressed: load, icon: const Icon(Icons.refresh))],
    ),
    body: RefreshIndicator(
      onRefresh: load,
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.folder_off_outlined, size: 44),
                    const SizedBox(height: 12),
                    Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : files.isEmpty
          ? const Center(child: Text('No matching files in accessible storage'))
          : widget.category.name == 'Images'
          ? ImageGalleryGrid(
              images: files
                  .map(
                    (item) => GalleryImage(
                      id: item.path,
                      path: item.path,
                      name: item.name,
                      size: item.size,
                    ),
                  )
                  .toList(),
              selectedIds: selectedPaths,
              selectionMode: selectingImages,
              onSelectionChanged: (next) => setState(() {
                selectedPaths
                  ..clear()
                  ..addAll(next);
              }),
              onSelectionModeChanged: (value) =>
                  setState(() => selectingImages = value),
              onOpen: (image, index) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FullScreenGalleryViewer(
                      images: files
                          .map(
                            (item) => GalleryImage(
                              id: item.path,
                              path: item.path,
                              name: item.name,
                              size: item.size,
                            ),
                          )
                          .toList(),
                      initialIndex: index,
                    ),
                  ),
                );
              },
            )
          : ListView.separated(
              itemCount: files.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final item = files[index];
                return ListTile(
                  onTap: () => open(item),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: FileThumbnail(
                        path: item.path,
                        name: item.name,
                        iconSize: 24,
                        cacheWidth: 256,
                      ),
                    ),
                  ),
                  title: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${formatBytes(item.size)} · ${item.storageName ?? 'Storage'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                );
              },
            ),
    ),
  );
}
