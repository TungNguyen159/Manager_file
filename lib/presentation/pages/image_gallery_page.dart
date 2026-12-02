import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatters.dart';
import '../../core/storage_service.dart';
import '../../core/refresh_bus.dart';
import '../../domain/entities/file_item.dart';
import '../../domain/entities/image_item.dart';
import '../../domain/repositories/file_repository.dart';
import '../../injection_container.dart';
import '../bloc/image_gallery_cubit.dart';
import '../widgets/image_gallery_grid.dart';
import 'file_browser_page.dart';

class ImageGalleryPage extends StatefulWidget {
  const ImageGalleryPage({super.key, this.initialStorageId = 'all'});
  final String initialStorageId;

  @override
  State<ImageGalleryPage> createState() => _ImageGalleryPageState();
}

class _ImageGalleryPageState extends State<ImageGalleryPage>
    with WidgetsBindingObserver {
  final selected = <String>{};
  bool selecting = false;
  final searchController = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    StorageService.volumeChanges.removeListener(_refreshGallery);
    RefreshBus.changes.removeListener(_refreshGallery);
    searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<ImageGalleryCubit>().load();
    }
  }

  void _refreshGallery() {
    context.read<ImageGalleryCubit>().load();
  }

  int selectedSize(ImageGalleryState state) => state.visible
      .where((item) => selected.contains(item.id))
      .fold(0, (sum, item) => sum + item.size);

  Future<bool> confirmDelete(
    BuildContext context,
    ImageGalleryCubit cubit,
    List<ImageItem> items,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete images?'),
        content: Text(
          '${items.length} image${items.length == 1 ? '' : 's'} will be permanently deleted.',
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
    if (confirmed != true) return false;
    final deleted = await cubit.delete(items);
    if (deleted && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${items.length} image${items.length == 1 ? '' : 's'} deleted',
          ),
        ),
      );
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete the selected images.')),
      );
    }
    return deleted;
  }

  Future<void> transferSelectedImages(
    ImageGalleryState state, {
    required bool move,
  }) async {
    final selectedImages = state.visible
        .where((image) => selected.contains(image.id))
        .toList();
    if (selectedImages.isEmpty) return;
    final destinations = state.volumes.where(
      (volume) =>
          volume.mounted &&
          (volume.hasFileAccess || volume.isPrimary) &&
          (volume.treeUri != null || volume.path != null),
    );
    if (destinations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No accessible destination storage is available.'),
        ),
      );
      return;
    }
    final repository = getIt<FileRepository>();
    final destination = await showDialog<String>(
      context: context,
      builder: (_) => DestinationFolderDialog(
        repository: repository,
        volumes: state.volumes,
      ),
    );
    if (destination == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(move ? 'Move selected images?' : 'Copy selected images?'),
        content: Text(
          '${selectedImages.length} image${selectedImages.length == 1 ? '' : 's'} will be ${move ? 'moved to' : 'copied to'} the selected folder.',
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

    var completed = 0;
    var skipped = 0;
    var cancelled = false;
    String? failure;
    final progress = ValueNotifier<double>(0);
    final currentFile = ValueNotifier<String>('');
    final completedFiles = ValueNotifier<int>(0);
    final progressDialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(move ? 'Moving images' : 'Copying images'),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: currentFile,
                builder: (_, name, __) =>
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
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
                    Text('$count of ${selectedImages.length} images'),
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
    for (final image in selectedImages) {
      if (cancelled) break;
      final volume = state.volumes
          .where((entry) => entry.id == image.storageId)
          .firstOrNull;
      final item = FileItem(
        path: image.path,
        name: image.name,
        isDirectory: false,
        size: image.size,
        modified: image.modified,
        storageId: volume?.id,
        storageName: volume?.name,
      );
      currentFile.value = image.name;
      try {
        final transferred = await _transferImage(item, destination, repository);
        if (!transferred) {
          skipped++;
        } else if (move) {
          if (!mounted) return;
          final deleted = await cubitDeleteImage(context, image);
          if (!deleted) {
            failure =
                'Copied ${image.name}, but its original could not be removed.';
            break;
          }
        }
        if (transferred) completed++;
        completedFiles.value = completed + skipped;
        progress.value = (completed + skipped) / selectedImages.length;
      } catch (error) {
        failure = 'Transfer failed for ${image.name}: $error';
        break;
      }
    }
    if (!cancelled && mounted) Navigator.of(context, rootNavigator: true).pop();
    await progressDialog;
    progress.dispose();
    currentFile.dispose();
    completedFiles.dispose();
    RefreshBus.notify(scope: 'images');
    if (!mounted) return;
    setState(() {
      selected.clear();
      selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failure ??
              (cancelled
                  ? '$completed of ${selectedImages.length} images transferred; remaining images were not started.'
                  : skipped > 0
                  ? '$completed images transferred; $skipped skipped.'
                  : '$completed image${completed == 1 ? '' : 's'} ${move ? 'moved' : 'copied'}.'),
        ),
      ),
    );
  }

  Future<bool> _transferImage(
    FileItem item,
    String destination,
    FileRepository repository,
  ) async {
    Future<void> perform({String? name, bool replace = false}) =>
        repository.copy(
          item,
          destination,
          destinationName: name,
          replaceExisting: replace,
        );
    try {
      await perform();
      return true;
    } on PlatformException catch (error) {
      if (error.code != 'name_conflict') rethrow;
    } catch (error) {
      if (!error.toString().toLowerCase().contains('already exists')) rethrow;
    }

    if (!mounted) return false;
    final choice = await showDialog<String>(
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
    if (choice == null || choice == 'skip') return false;
    if (choice == 'replace') {
      await perform(replace: true);
      return true;
    }

    final existing = (await repository.listDirectory(
      destination,
    )).map((entry) => entry.name.toLowerCase()).toSet();
    final dot = item.name.lastIndexOf('.');
    final hasExtension = dot > 0;
    final stem = hasExtension ? item.name.substring(0, dot) : item.name;
    final extension = hasExtension ? item.name.substring(dot) : '';
    var suffix = 1;
    while (true) {
      final candidate = '$stem (copy $suffix)$extension';
      if (!existing.contains(candidate.toLowerCase())) {
        await perform(name: candidate);
        return true;
      }
      suffix++;
    }
  }

  Future<bool> cubitDeleteImage(BuildContext context, ImageItem image) async {
    return context.read<ImageGalleryCubit>().deleteOne(image);
  }

  void openFilter(BuildContext context, ImageGalleryCubit cubit) {
    var draft = cubit.state.filter;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          const categories = <String>[
            'All images',
            'Large images',
            'Very large images',
            'Small images',
            'Recently added',
            'Screenshots',
          ];
          const extensions = <String?>[
            null,
            'jpg',
            'jpeg',
            'png',
            'webp',
            'gif',
            'heic',
            'bmp',
          ];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Filter images',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            setSheetState(() => draft = const ImageFilter()),
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Category'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: categories
                        .map(
                          (category) => ChoiceChip(
                            label: Text(category),
                            selected: draft.category == category,
                            onSelected: (_) => setSheetState(
                              () => draft = draft.copyWith(category: category),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('Storage source'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children:
                        [
                              const ('all', 'All Storage'),
                              ...cubit.state.volumes
                                  .where(
                                    (volume) =>
                                        volume.isPrimary || volume.isRemovable,
                                  )
                                  .map((volume) => (volume.id, volume.name)),
                            ]
                            .map(
                              (source) => ChoiceChip(
                                label: Text(source.$2),
                                selected: draft.storageId == source.$1,
                                onSelected: (_) => setSheetState(() {
                                  draft = draft.copyWith(storageId: source.$1);
                                }),
                              ),
                            )
                            .toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('File extension'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: extensions
                        .map(
                          (extension) => ChoiceChip(
                            label: Text(extension?.toUpperCase() ?? 'All'),
                            selected: draft.extension == extension,
                            onSelected: (_) => setSheetState(
                              () => draft = draft.copyWith(
                                extension: extension,
                                clearExtension: extension == null,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () {
                            cubit.applyFilter(draft);
                            Navigator.pop(sheetContext);
                          },
                          child: const Text('Apply'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void openSort(BuildContext context, ImageGalleryCubit cubit) {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children:
              [
                    'Name A-Z',
                    'Name Z-A',
                    'Largest file first',
                    'Smallest file first',
                    'Newest first',
                    'Oldest first',
                  ]
                  .map(
                    (sort) => RadioListTile<String>(
                      title: Text(sort),
                      value: sort,
                      groupValue: cubit.state.sort,
                      onChanged: (value) {
                        if (value != null) {
                          cubit.applyFilter(cubit.state.filter, value);
                        }
                        Navigator.pop(sheetContext);
                      },
                    ),
                  )
                  .toList(),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StorageService.volumeChanges.addListener(_refreshGallery);
    RefreshBus.changes.addListener(_refreshGallery);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cubit = context.read<ImageGalleryCubit>();
      if (widget.initialStorageId != 'all') {
        cubit.applyFilter(
          cubit.state.filter.copyWith(storageId: widget.initialStorageId),
        );
      }
      cubit.load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ImageGalleryCubit, ImageGalleryState>(
      builder: (context, state) {
        final cubit = context.read<ImageGalleryCubit>();
        return Scaffold(
          appBar: selecting
              ? AppBar(
                  title: Text('${selected.length} selected'),
                  actions: [
                    IconButton(
                      tooltip: 'Select all',
                      onPressed: () => setState(() {
                        selected
                          ..clear()
                          ..addAll(state.visible.map((item) => item.id));
                      }),
                      icon: const Icon(Icons.select_all),
                    ),
                    IconButton(
                      tooltip: 'Delete selected',
                      onPressed: selected.isEmpty
                          ? null
                          : () async {
                              final items = state.visible
                                  .where((item) => selected.contains(item.id))
                                  .toList();
                              final deleted = await confirmDelete(
                                context,
                                cubit,
                                items,
                              );
                              if (deleted && mounted) {
                                setState(() {
                                  selected.clear();
                                  selecting = false;
                                });
                              }
                            },
                      icon: const Icon(Icons.delete_outline),
                    ),
                    IconButton(
                      tooltip: 'Cancel selection',
                      onPressed: () => setState(() {
                        selected.clear();
                        selecting = false;
                      }),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                )
              : AppBar(
                  title: const Text('Images'),
                  actions: [
                    IconButton(
                      onPressed: () => showSearch<String>(
                        context: context,
                        delegate: _ImageSearchDelegate(cubit),
                      ),
                      icon: const Icon(Icons.search),
                    ),
                    IconButton(
                      onPressed: () => openFilter(context, cubit),
                      icon: const Icon(Icons.tune),
                    ),
                    IconButton(
                      onPressed: () => openSort(context, cubit),
                      icon: const Icon(Icons.sort),
                    ),
                  ],
                ),
          body: state.loading
              ? const Center(child: CircularProgressIndicator())
              : state.permissionDenied
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.photo_library_outlined, size: 48),
                      const SizedBox(height: 12),
                      const Text('Photo access is needed'),
                      FilledButton(
                        onPressed: openAppSettings,
                        child: const Text('Open settings'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${state.visible.length} images',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            state.sort,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: state.visible.isEmpty
                          ? const Center(
                              child: Text('No images match your filters'),
                            )
                          : ImageGalleryGrid(
                              images: state.visible
                                  .map(
                                    (image) => GalleryImage(
                                      id: image.id,
                                      path: image.path,
                                      name: image.name,
                                      size: image.size,
                                      width: image.width,
                                      height: image.height,
                                    ),
                                  )
                                  .toList(),
                              selectedIds: selected,
                              selectionMode: selecting,
                              onSelectionChanged: (next) => setState(
                                () => selected
                                  ..clear()
                                  ..addAll(next),
                              ),
                              onSelectionModeChanged: (value) =>
                                  setState(() => selecting = value),
                              onOpen: (image, index) {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => FullScreenGalleryViewer(
                                      images: state.visible
                                          .map(
                                            (item) => GalleryImage(
                                              id: item.id,
                                              path: item.path,
                                              name: item.name,
                                              size: item.size,
                                              width: item.width,
                                              height: item.height,
                                            ),
                                          )
                                          .toList(),
                                      initialIndex: index,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
          bottomNavigationBar: selecting
              ? SafeArea(
                  child: Container(
                    height: 64,
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: Theme.of(context).dividerColor),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        Text(
                          formatBytes(selectedSize(state)),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        IconButton(
                          onPressed: selected.isEmpty
                              ? null
                              : () async {
                                  final items = state.visible
                                      .where(
                                        (item) => selected.contains(item.id),
                                      )
                                      .toList();
                                  final deleted = await confirmDelete(
                                    context,
                                    cubit,
                                    items,
                                  );
                                  if (deleted) {
                                    setState(() {
                                      selected.clear();
                                      selecting = false;
                                    });
                                  }
                                },
                          icon: const Icon(Icons.delete_outline),
                        ),
                        IconButton(
                          onPressed: selected.isEmpty
                              ? null
                              : () async {
                                  final files = state.visible
                                      .where(
                                        (item) => selected.contains(item.id),
                                      )
                                      .map((item) => XFile(item.path))
                                      .toList();
                                  await SharePlus.instance.share(
                                    ShareParams(files: files),
                                  );
                                },
                          icon: const Icon(Icons.share_outlined),
                        ),
                        IconButton(
                          onPressed: selected.isEmpty
                              ? null
                              : () => transferSelectedImages(state, move: true),
                          icon: const Icon(Icons.drive_file_move_outline),
                        ),
                        IconButton(
                          onPressed: selected.isEmpty
                              ? null
                              : () =>
                                    transferSelectedImages(state, move: false),
                          icon: const Icon(Icons.copy_outlined),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }
}

class _ImageSearchDelegate extends SearchDelegate<String> {
  _ImageSearchDelegate(this.cubit);
  final ImageGalleryCubit cubit;

  @override
  List<Widget>? buildActions(BuildContext context) => [
    IconButton(onPressed: () => query = '', icon: const Icon(Icons.clear)),
  ];
  @override
  Widget? buildLeading(BuildContext context) => IconButton(
    onPressed: () => close(context, ''),
    icon: const Icon(Icons.arrow_back),
  );
  @override
  Widget buildResults(BuildContext context) {
    cubit.applyFilter(cubit.state.filter.copyWith(search: query));
    close(context, query);
    return const SizedBox.shrink();
  }

  @override
  Widget buildSuggestions(BuildContext context) => const SizedBox.shrink();
}
