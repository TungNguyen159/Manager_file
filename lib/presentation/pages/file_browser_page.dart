import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/services.dart';

import '../../core/formatters.dart';
import '../../core/recent_files_service.dart';
import '../../core/refresh_bus.dart';
import '../../core/storage_service.dart';
import '../../domain/entities/file_item.dart';
import '../../domain/repositories/file_repository.dart';
import '../widgets/file_thumbnail.dart';
import '../widgets/image_gallery_grid.dart';

class FileBrowserPage extends StatefulWidget {
  const FileBrowserPage({
    super.key,
    required this.repository,
    required this.initialPath,
    required this.volume,
    required this.volumes,
  });
  final FileRepository repository;
  final String initialPath;
  final StorageVolumeInfo volume;
  final List<StorageVolumeInfo> volumes;

  @override
  State<FileBrowserPage> createState() => _FileBrowserPageState();
}

class _FileBrowserPageState extends State<FileBrowserPage>
    with WidgetsBindingObserver {
  static const _nativeChannel = MethodChannel('files_image/native');
  late String currentPath;
  List<FileItem> items = [];
  bool loading = true;
  bool grid = false;
  bool gridPreferenceTouched = false;
  String sort = 'Name';
  String search = '';
  String? loadError;
  final Set<String> selectedImagePaths = <String>{};
  bool selectingImages = false;
  late final List<String> pathStack;
  late final List<String> breadcrumbNames;
  bool refreshing = false;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    currentPath = widget.initialPath;
    pathStack = [widget.initialPath];
    breadcrumbNames = [widget.volume.name];
    WidgetsBinding.instance.addObserver(this);
    StorageService.volumeChanges.addListener(_onStorageChanged);
    RefreshBus.changes.addListener(load);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    StorageService.volumeChanges.removeListener(_onStorageChanged);
    RefreshBus.changes.removeListener(load);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _onStorageChanged();
  }

  Future<void> _onStorageChanged() async {
    final currentVolumes = await StorageService().getStorageVolumes();
    if (!mounted) return;
    final current = currentVolumes
        .where((entry) => entry.id == widget.volume.id)
        .firstOrNull;
    if (current == null || !current.mounted) {
      setState(() => loadError = '${widget.volume.name} is unavailable.');
      return;
    }
    await load();
  }

  Future<void> load() async {
    if (refreshing) return;
    refreshing = true;
    final version = ++_loadVersion;
    if (mounted) {
      setState(() {
        if (items.isEmpty) loading = true;
        loadError = null;
      });
    }
    try {
      final value = await widget.repository.listDirectory(currentPath);
      if (!mounted || version != _loadVersion) return;
      items = _applySort(
        value
            .map(
              (item) => item.withStorage(widget.volume.id, widget.volume.name),
            )
            .toList(),
      );
      if (!gridPreferenceTouched) {
        grid = items.any((item) => !item.isDirectory && isImageFile(item.name));
      }
    } on PlatformException catch (error) {
      if (!mounted || version != _loadVersion) return;
      items = [];
      loadError = error.code == 'permission_denied'
          ? 'SD card access was denied or revoked. Reopen the storage card and grant access again.'
          : 'This folder is unavailable: ${error.message ?? error.code}';
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      items = [];
      loadError = 'This folder is unavailable or access has been revoked.';
    }
    if (mounted && version == _loadVersion) {
      setState(() {
        loading = false;
        refreshing = false;
      });
    }
  }

  List<FileItem> _applySort(List<FileItem> value) {
    final filtered = value
        .where((item) => item.name.toLowerCase().contains(search.toLowerCase()))
        .toList();
    filtered.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      if (sort == 'Size') return b.size.compareTo(a.size);
      if (sort == 'Newest') return b.modified.compareTo(a.modified);
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return filtered;
  }

  void navigate(FileItem item) {
    selectedImagePaths.clear();
    selectingImages = false;
    if (!item.isDirectory) {
      if (isImageFile(item.name)) {
        _openImage(item);
      } else {
        openItem(item);
      }
      return;
    }
    gridPreferenceTouched = false;
    setState(() => currentPath = item.path);
    pathStack.add(item.path);
    breadcrumbNames.add(item.name);
    load();
  }

  void _openImage(FileItem item) {
    final images = items
        .where((entry) => !entry.isDirectory && isImageFile(entry.name))
        .toList();
    final index = images.indexWhere((entry) => entry.path == item.path);
    if (index < 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FullScreenGalleryViewer(
          images: images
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
          onOperation: (action, galleryImage) async {
            final item = images
                .where((entry) => entry.path == galleryImage.path)
                .firstOrNull;
            if (item != null) await handleOperation(action, item);
          },
        ),
      ),
    );
  }

  Future<String?> promptText(String title, {String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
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
    return result;
  }

  Future<void> createFolder() async {
    final name = await promptText('Create folder');
    if (name == null || name.isEmpty) return;
    await widget.repository.createFolder(currentPath, name);
    RefreshBus.notify(scope: 'browser');
    await load();
  }

  Future<void> renameItem(FileItem item) async {
    final name = await promptText('Rename', initial: item.name);
    if (name == null || name.isEmpty) return;
    await widget.repository.rename(item, name);
    RefreshBus.notify(scope: 'browser');
    await load();
  }

  Future<bool> deleteItem(FileItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete permanently?'),
        content: Text(item.name),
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
    if (confirmed != true) return false;
    try {
      await widget.repository.delete(item);
      RefreshBus.notify(scope: 'browser');
      await load();
      return true;
    } on PlatformException catch (error) {
      if (mounted) {
        final message = switch (error.code) {
          'permission_denied' => 'SD card access was denied or revoked.',
          'insufficient_space' =>
            'The storage operation could not be completed.',
          _ => error.message ?? 'Could not delete the selected image.',
        };
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return false;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not delete the selected image: $error'),
          ),
        );
      }
      return false;
    }
  }

  Future<void> deleteSelectedImages() async {
    final selected = items
        .where((item) => selectedImagePaths.contains(item.path))
        .toList();
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete selected items?'),
        content: Text(
          '${selected.length} selected item${selected.length == 1 ? '' : 's'} will be permanently deleted.',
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
        deletedCount++;
      } on PlatformException catch (error) {
        failure = switch (error.code) {
          'permission_denied' => 'SD card access was denied or revoked.',
          _ => error.message ?? 'Could not delete all selected items.',
        };
        break;
      } catch (_) {
        failure = 'Could not delete all selected items.';
        break;
      }
    }
    await load();
    if (mounted) {
      setState(() {
        selectedImagePaths.clear();
        selectingImages = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failure ??
                '$deletedCount item${deletedCount == 1 ? '' : 's'} deleted',
          ),
        ),
      );
    }
  }

  Future<void> transferSelectedItems({required bool move}) async {
    final selected = items
        .where((item) => selectedImagePaths.contains(item.path))
        .toList();
    if (selected.isEmpty) return;
    final hasDestination = widget.volumes.any(
      (volume) =>
          volume.mounted &&
          (volume.hasFileAccess || volume.isPrimary) &&
          (volume.treeUri != null || volume.path != null),
    );
    if (!hasDestination) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No accessible destination storage is available.'),
        ),
      );
      return;
    }
    final destination = await showDialog<String>(
      context: context,
      builder: (_) => DestinationFolderDialog(
        repository: widget.repository,
        volumes: widget.volumes,
      ),
    );
    if (destination == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(move ? 'Move selected items?' : 'Copy selected items?'),
        content: Text(
          '${selected.length} item${selected.length == 1 ? '' : 's'} will be ${move ? 'moved to' : 'copied to'} the selected folder.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(move ? 'Move' : 'Copy'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    var cancelled = false;
    var completed = 0;
    var skipped = 0;
    String currentName = '';
    final progress = ValueNotifier<double>(0);
    final currentFile = ValueNotifier<String>('');
    final completedFiles = ValueNotifier<int>(0);
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(move ? 'Moving files' : 'Copying files'),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: currentFile,
                builder: (_, name, __) => Text(
                  name.isEmpty ? 'Preparing...' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (_, value, __) =>
                    LinearProgressIndicator(value: value),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<int>(
                valueListenable: completedFiles,
                builder: (_, count, __) =>
                    Text('$count of ${selected.length} files'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.pop(dialogContext);
            },
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    String? failure;
    for (final item in selected) {
      if (cancelled) break;
      currentName = item.name;
      currentFile.value = currentName;
      try {
        final transferred = await _transferOne(item, destination, move: move);
        if (transferred) {
          completed++;
        } else {
          skipped++;
        }
        completedFiles.value = completed + skipped;
        progress.value = (completed + skipped) / selected.length;
      } on PlatformException catch (error) {
        failure = switch (error.code) {
          'insufficient_space' =>
            'Not enough space on the destination storage.',
          'permission_denied' => 'Storage access was denied or revoked.',
          'name_conflict' => 'A destination item already has this name.',
          _ => error.message ?? 'Transfer failed for $currentName.',
        };
        break;
      } catch (error) {
        failure = 'Transfer failed for $currentName: $error';
        break;
      }
    }

    RefreshBus.notify(scope: 'browser');
    if (!cancelled && mounted) Navigator.of(context, rootNavigator: true).pop();
    await dialog;
    progress.dispose();
    currentFile.dispose();
    completedFiles.dispose();
    await load();
    if (!mounted) return;
    setState(() {
      selectedImagePaths.clear();
      selectingImages = false;
    });
    final message =
        failure ??
        (cancelled
            ? '$completed of ${selected.length} items transferred; remaining items were not started.'
            : skipped > 0
            ? '$completed items transferred; $skipped skipped.'
            : '$completed item${completed == 1 ? '' : 's'} ${move ? 'moved' : 'copied'}.');
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> shareSelectedItems() async {
    final selected = items
        .where((item) => selectedImagePaths.contains(item.path))
        .toList();
    if (selected.isEmpty) return;
    try {
      if (selected.every((item) => item.path.startsWith('content://'))) {
        await _nativeChannel.invokeMethod<void>('shareSafDocuments', {
          'uris': selected.map((item) => item.path).toList(),
        });
      } else if (selected.every(
        (item) => !item.path.startsWith('content://'),
      )) {
        await SharePlus.instance.share(
          ShareParams(files: selected.map((item) => XFile(item.path)).toList()),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Select files from one storage location to share together.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not share the selected items: $error')),
        );
      }
    }
  }

  Future<bool> _transferOne(
    FileItem item,
    String destination, {
    required bool move,
  }) async {
    Future<void> perform({String? name, bool replace = false}) => move
        ? widget.repository.move(
            item,
            destination,
            destinationName: name,
            replaceExisting: replace,
          )
        : widget.repository.copy(
            item,
            destination,
            destinationName: name,
            replaceExisting: replace,
          );

    try {
      await perform();
      return true;
    } catch (error) {
      final isNameConflict = error is PlatformException
          ? error.code == 'name_conflict'
          : error.toString().toLowerCase().contains('already exists');
      if (!isNameConflict) {
        rethrow;
      }
      if (!mounted) return false;
      final resolution = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('A file with this name exists'),
          content: Text(item.name),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'skip'),
              child: const Text('Skip'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'keepBoth'),
              child: const Text('Keep Both'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'replace'),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (resolution == null || resolution == 'skip') return false;
      if (resolution == 'replace') {
        await perform(replace: true);
      } else {
        final targetName = await _availableCopyName(item, destination);
        await perform(name: targetName);
      }
      return true;
    }
  }

  Future<String> _availableCopyName(FileItem item, String destination) async {
    final existing = (await widget.repository.listDirectory(
      destination,
    )).map((entry) => entry.name.toLowerCase()).toSet();
    final extensionIndex = item.name.lastIndexOf('.');
    final hasExtension = !item.isDirectory && extensionIndex > 0;
    final stem = hasExtension
        ? item.name.substring(0, extensionIndex)
        : item.name;
    final extension = hasExtension ? item.name.substring(extensionIndex) : '';
    var suffix = 1;
    while (true) {
      final candidate = '$stem (copy $suffix)$extension';
      if (!existing.contains(candidate.toLowerCase())) return candidate;
      suffix++;
    }
  }

  void showDetails(FileItem item) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Text('Type: ${item.isDirectory ? 'Folder' : 'File'}'),
              Text('Size: ${item.isDirectory ? '—' : formatBytes(item.size)}'),
              Text('Modified: ${formatDate(item.modified)}'),
              Text('Storage: ${item.storageName ?? widget.volume.name}'),
              const SizedBox(height: 8),
              SelectableText(item.path),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> operation(String value, String label, IconData icon) =>
      PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 10),
            Text(label),
          ],
        ),
      );

  Future<void> handleOperation(String value, FileItem item) async {
    switch (value) {
      case 'open':
        await openItem(item);
      case 'share':
        if (item.path.startsWith('content://')) {
          await _nativeChannel.invokeMethod<void>('shareSafDocument', {
            'uri': item.path,
          });
        } else {
          await SharePlus.instance.share(
            ShareParams(files: [XFile(item.path)]),
          );
        }
      case 'rename':
        await renameItem(item);
      case 'delete':
        await deleteItem(item);
      case 'details':
        showDetails(item);
      case 'copy':
      case 'move':
        setState(() {
          selectedImagePaths
            ..clear()
            ..add(item.path);
          selectingImages = true;
        });
        await transferSelectedItems(move: value == 'move');
    }
  }

  Future<void> openItem(FileItem item) async {
    await RecentFilesService().record(
      RecentFileEntry(
        path: item.path,
        name: item.name,
        storageId: widget.volume.id,
        storageName: widget.volume.name,
        openedAt: DateTime.now(),
      ),
    );
    if (item.path.startsWith('content://')) {
      await _nativeChannel.invokeMethod<void>('openSafDocument', {
        'uri': item.path,
      });
    } else {
      await OpenFilex.open(item.path);
    }
  }

  //main menu
  @override
  Widget build(BuildContext context) {
    final currentName = breadcrumbNames.last;
    return Scaffold(
      appBar: AppBar(
        title: selectingImages
            ? Text('${selectedImagePaths.length} selected')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.volume.name,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    currentName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
        actions: selectingImages
            ? [
                IconButton(
                  tooltip: 'Select all items',
                  onPressed: () => setState(() {
                    selectedImagePaths
                      ..clear()
                      ..addAll(items.map((item) => item.path));
                  }),
                  icon: const Icon(Icons.select_all),
                ),
                IconButton(
                  tooltip: 'Copy selected',
                  onPressed: selectedImagePaths.isEmpty
                      ? null
                      : () => transferSelectedItems(move: false),
                  icon: const Icon(Icons.copy_outlined),
                ),
                IconButton(
                  tooltip: 'Move selected',
                  onPressed: selectedImagePaths.isEmpty
                      ? null
                      : () => transferSelectedItems(move: true),
                  icon: const Icon(Icons.drive_file_move_outlined),
                ),
                IconButton(
                  tooltip: 'Share selected',
                  onPressed: selectedImagePaths.isEmpty
                      ? null
                      : shareSelectedItems,
                  icon: const Icon(Icons.share_outlined),
                ),
                IconButton(
                  tooltip: 'Delete selected',
                  onPressed: selectedImagePaths.isEmpty
                      ? null
                      : deleteSelectedImages,
                  icon: const Icon(Icons.delete_outline),
                ),
                IconButton(
                  tooltip: 'Cancel selection',
                  onPressed: () => setState(() {
                    selectedImagePaths.clear();
                    selectingImages = false;
                  }),
                  icon: const Icon(Icons.close),
                ),
              ]
            : [
                IconButton(
                  onPressed: () => setState(() {
                    grid = !grid;
                    gridPreferenceTouched = true;
                  }),
                  icon: Icon(grid ? Icons.view_list : Icons.grid_view),
                ),
                PopupMenuButton<String>(
                  onSelected: (value) => setState(() {
                    sort = value;
                    items = _applySort(items);
                  }),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'Name',
                      child: Text('Sort by name'),
                    ),
                    const PopupMenuItem(
                      value: 'Size',
                      child: Text('Sort by size'),
                    ),
                    const PopupMenuItem(
                      value: 'Newest',
                      child: Text('Sort by newest'),
                    ),
                  ],
                ),
                IconButton(
                  onPressed: createFolder,
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
              ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              scrollDirection: Axis.horizontal,
              itemCount: breadcrumbNames.length,
              separatorBuilder: (_, _) =>
                  const Icon(Icons.chevron_right, size: 18),
              itemBuilder: (context, index) => TextButton(
                onPressed: index == breadcrumbNames.length - 1
                    ? null
                    : () {
                        gridPreferenceTouched = false;
                        setState(() {
                          currentPath = pathStack[index];
                          pathStack.removeRange(index + 1, pathStack.length);
                          breadcrumbNames.removeRange(
                            index + 1,
                            breadcrumbNames.length,
                          );
                        });
                        load();
                      },
                child: Text(breadcrumbNames[index]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              onChanged: (value) => setState(() {
                search = value;
                items = _applySort(items);
              }),
              decoration: InputDecoration(
                hintText: 'Search in this folder',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : loadError != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storage_outlined, size: 44),
                        const SizedBox(height: 8),
                        Text(loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: load,
                    child: items.isEmpty
                        ? const ListTile(
                            title: Center(child: Text('This folder is empty')),
                          )
                        : grid
                        ? (items.every(
                                (item) =>
                                    item.isDirectory == false &&
                                    isImageFile(item.name),
                              )
                              ? ImageGalleryGrid(
                                  images: items
                                      .where(
                                        (item) =>
                                            !item.isDirectory &&
                                            isImageFile(item.name),
                                      )
                                      .map(
                                        (item) => GalleryImage(
                                          id: item.path,
                                          path: item.path,
                                          name: item.name,
                                          size: item.size,
                                        ),
                                      )
                                      .toList(),
                                  selectedIds: selectedImagePaths,
                                  selectionMode: selectingImages,
                                  onSelectionChanged: (next) => setState(() {
                                    selectedImagePaths
                                      ..clear()
                                      ..addAll(next);
                                  }),
                                  onSelectionModeChanged: (value) =>
                                      setState(() => selectingImages = value),
                                  onOpen: (image, index) {
                                    final item = items.firstWhere(
                                      (entry) => entry.path == image.path,
                                    );
                                    _openImage(item);
                                  },
                                )
                              : GridView.builder(
                                  padding: const EdgeInsets.all(12),
                                  itemCount: items.length,
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount:
                                            items.any(
                                              (item) =>
                                                  !item.isDirectory &&
                                                  isImageFile(item.name),
                                            )
                                            ? 2
                                            : 3,
                                        mainAxisSpacing: 8,
                                        crossAxisSpacing: 8,
                                      ),
                                  itemBuilder: (context, index) =>
                                      _FileGridTile(
                                        item: items[index],
                                        selected: selectedImagePaths.contains(
                                          items[index].path,
                                        ),
                                        selectionMode: selectingImages,
                                        onSelectionChanged: (path, selected) =>
                                            setState(() {
                                              if (selected) {
                                                selectedImagePaths.add(path);
                                              } else {
                                                selectedImagePaths.remove(path);
                                              }
                                              if (selectedImagePaths.isEmpty) {
                                                selectingImages = false;
                                              }
                                            }),
                                        onSelectionModeChanged: (value) =>
                                            setState(
                                              () => selectingImages = value,
                                            ),
                                        onTap: () => navigate(items[index]),
                                        onMenu: (value) => handleOperation(
                                          value,
                                          items[index],
                                        ),
                                      ),
                                ))
                        : ListView.separated(
                            padding: const EdgeInsets.only(bottom: 16),
                            itemCount: items.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) => _FileTile(
                              item: items[index],
                              selected: selectedImagePaths.contains(
                                items[index].path,
                              ),
                              selectionMode: selectingImages,
                              onSelectionChanged: (path, selected) =>
                                  setState(() {
                                    if (selected) {
                                      selectedImagePaths.add(path);
                                    } else {
                                      selectedImagePaths.remove(path);
                                    }
                                    if (selectedImagePaths.isEmpty) {
                                      selectingImages = false;
                                    }
                                  }),
                              onSelectionModeChanged: (value) =>
                                  setState(() => selectingImages = value),
                              onTap: () => navigate(items[index]),
                              onMenu: (value) =>
                                  handleOperation(value, items[index]),
                            ),
                          ),
                  ),
          ),
        ],
      ),
      floatingActionButton: pathStack.length > 1
          ? FloatingActionButton.small(
              onPressed: () {
                if (pathStack.length > 1) {
                  pathStack.removeLast();
                  gridPreferenceTouched = false;
                  setState(() => currentPath = pathStack.last);
                }
                load();
              },
              tooltip: 'Parent folder',
              child: const Icon(Icons.arrow_upward),
            )
          : null,
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({
    required this.item,
    required this.selected,
    required this.selectionMode,
    required this.onSelectionChanged,
    required this.onSelectionModeChanged,
    required this.onTap,
    required this.onMenu,
  });
  final FileItem item;
  final bool selected;
  final bool selectionMode;
  final void Function(String path, bool selected) onSelectionChanged;
  final ValueChanged<bool> onSelectionModeChanged;
  final VoidCallback onTap;
  final ValueChanged<String> onMenu;

  @override
  Widget build(BuildContext context) {
    final isPreviewable =
        !item.isDirectory &&
        (isImageFile(item.name) || isVideoFile(item.name)) &&
        !isVidFile(item.name);
    return ListTile(
      selected: selected,
      onLongPress: () {
        onSelectionModeChanged(true);
        onSelectionChanged(item.path, true);
      },
      onTap: () {
        if (selectionMode) {
          onSelectionChanged(item.path, !selected);
        } else {
          onTap();
        }
      },
      leading: isPreviewable
          ? ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 48,
                height: 48,
                child: FileThumbnail(
                  path: item.path,
                  name: item.name,
                  cacheWidth: 256,
                  iconSize: 24,
                ),
              ),
            )
          : CircleAvatar(
              backgroundColor: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest,
              child: Icon(
                item.isDirectory ? Icons.folder : fileTypeIcon(item.name),
              ),
            ),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${item.isDirectory ? 'Folder' : formatBytes(item.size)} · ${item.storageName ?? 'Storage'}',
      ),
      trailing: PopupMenuButton<String>(
        onSelected: onMenu,
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'open', child: Text('Open')),
          const PopupMenuItem(value: 'share', child: Text('Share')),
          const PopupMenuItem(value: 'copy', child: Text('Copy to...')),
          const PopupMenuItem(value: 'move', child: Text('Move to...')),
          const PopupMenuItem(value: 'rename', child: Text('Rename')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
          const PopupMenuItem(value: 'details', child: Text('Details')),
        ],
      ),
    );
  }
}

class _FileGridTile extends StatelessWidget {
  const _FileGridTile({
    required this.item,
    required this.selected,
    required this.selectionMode,
    required this.onSelectionChanged,
    required this.onSelectionModeChanged,
    required this.onTap,
    required this.onMenu,
  });
  final FileItem item;
  final bool selected;
  final bool selectionMode;
  final void Function(String path, bool selected) onSelectionChanged;
  final ValueChanged<bool> onSelectionModeChanged;
  final VoidCallback onTap;
  final ValueChanged<String> onMenu;

  @override
  Widget build(BuildContext context) {
    if (!item.isDirectory && isImageFile(item.name)) {
      return GestureDetector(
        onLongPress: () {
          onSelectionModeChanged(true);
          onSelectionChanged(item.path, true);
        },
        onTap: () {
          if (selectionMode) {
            onSelectionChanged(item.path, !selected);
          } else {
            onTap();
          }
        },
        child: ImageGalleryTile(
          image: GalleryImage(
            id: item.path,
            path: item.path,
            name: item.name,
            size: item.size,
          ),
          selected: selected,
        ),
      );
    }
    return Card(
      color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onLongPress: () {
          onSelectionModeChanged(true);
          onSelectionChanged(item.path, true);
        },
        onTap: () {
          if (selectionMode) {
            onSelectionChanged(item.path, !selected);
          } else {
            onTap();
          }
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  item.isDirectory
                      ? Center(
                          child: Icon(
                            Icons.folder_outlined,
                            size: 42,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        )
                      : FileThumbnail(
                          path: item.path,
                          name: item.name,
                          fit: BoxFit.contain,
                          cacheWidth: 512,
                          iconSize: 38,
                        ),
                  if (!item.isDirectory && isImageFile(item.name))
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          formatBytes(item.size),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    onSelected: onMenu,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'open', child: Text('Open')),
                      PopupMenuItem(value: 'share', child: Text('Share')),
                      PopupMenuItem(value: 'copy', child: Text('Copy to...')),
                      PopupMenuItem(value: 'move', child: Text('Move to...')),
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                      PopupMenuItem(value: 'details', child: Text('Details')),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DestinationFolderDialog extends StatefulWidget {
  const DestinationFolderDialog({
    super.key,
    required this.repository,
    required this.volumes,
  });

  final FileRepository repository;
  final List<StorageVolumeInfo> volumes;

  @override
  State<DestinationFolderDialog> createState() =>
      _DestinationFolderDialogState();
}

class _DestinationFolderDialogState extends State<DestinationFolderDialog> {
  late StorageVolumeInfo selected;
  late String path;
  late List<String> pathStack;
  List<FileItem> folders = [];
  bool loading = false;

  List<StorageVolumeInfo> get availableVolumes => widget.volumes
      .where(
        (volume) =>
            volume.mounted &&
            (volume.hasFileAccess || volume.isPrimary) &&
            (volume.treeUri != null || volume.path != null),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    final choices = availableVolumes;
    selected =
        choices.where((volume) => volume.hasFileAccess).firstOrNull ??
        choices.first;
    path = selected.rootReference!;
    pathStack = [path];
    loadFolders();
  }

  Future<void> loadFolders() async {
    setState(() => loading = true);
    try {
      folders = (await widget.repository.listDirectory(
        path,
      )).where((item) => item.isDirectory).toList();
    } catch (_) {
      folders = [];
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> createDestinationFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Create folder'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Folder name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await widget.repository.createFolder(path, name);
      await loadFolders();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create folder: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canGoUp = pathStack.length > 1;
    return AlertDialog(
      title: const Text('Choose destination'),
      content: SizedBox(
        width: double.maxFinite,
        height: 360,
        child: Column(
          children: [
            DropdownButtonFormField<StorageVolumeInfo>(
              value: selected,
              items: availableVolumes
                  .map(
                    (volume) => DropdownMenuItem(
                      value: volume,
                      child: Text(volume.name),
                    ),
                  )
                  .toList(),
              onChanged: (volume) async {
                if (volume == null) return;
                if (volume.isPrimary && !volume.hasFileAccess) {
                  final permission = volume.androidApiLevel >= 30
                      ? await Permission.manageExternalStorage.request()
                      : await Permission.storage.request();
                  if (!context.mounted) return;
                  if (!permission.isGranted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Internal storage access was not granted.',
                        ),
                      ),
                    );
                    return;
                  }
                }
                setState(() {
                  selected = volume;
                  path = volume.rootReference!;
                  pathStack = [path];
                });
                loadFolders();
              },
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: canGoUp
                    ? () {
                        pathStack.removeLast();
                        setState(() => path = pathStack.last);
                        loadFolders();
                      }
                    : null,
                icon: const Icon(Icons.arrow_upward),
                label: const Text('Parent folder'),
              ),
            ),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      children: folders
                          .map(
                            (folder) => ListTile(
                              leading: const Icon(Icons.folder_outlined),
                              title: Text(
                                folder.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () {
                                setState(() {
                                  path = folder.path;
                                  pathStack.add(path);
                                });
                                loadFolders();
                              },
                            ),
                          )
                          .toList(),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: createDestinationFolder,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('New folder'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, path),
          child: const Text('Select folder'),
        ),
      ],
    );
  }
}
