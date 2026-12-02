import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatters.dart';
import 'file_thumbnail.dart';

class GalleryImage {
  const GalleryImage({
    required this.id,
    required this.path,
    required this.name,
    required this.size,
    this.width,
    this.height,
  });

  final String id;
  final String path;
  final String name;
  final int size;
  final int? width;
  final int? height;
}

class ImageGalleryGrid extends StatelessWidget {
  const ImageGalleryGrid({
    super.key,
    required this.images,
    required this.selectedIds,
    required this.selectionMode,
    required this.onSelectionChanged,
    required this.onSelectionModeChanged,
    required this.onOpen,
  });

  final List<GalleryImage> images;
  final Set<String> selectedIds;
  final bool selectionMode;
  final ValueChanged<Set<String>> onSelectionChanged;
  final ValueChanged<bool> onSelectionModeChanged;
  final void Function(GalleryImage image, int index) onOpen;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      itemCount: images.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1,
      ),
      itemBuilder: (context, index) {
        final image = images[index];
        final selected = selectedIds.contains(image.id);
        return GestureDetector(
          onLongPress: () {
            onSelectionModeChanged(true);
            final next = {...selectedIds, image.id};
            onSelectionChanged(next);
          },
          onTap: () {
            if (selectionMode) {
              final next = <String>{...selectedIds};
              if (selected) {
                next.remove(image.id);
              } else {
                next.add(image.id);
              }
              onSelectionChanged(next);
              if (next.isEmpty) onSelectionModeChanged(false);
            } else {
              onOpen(image, index);
            }
          },
          child: ImageGalleryTile(image: image, selected: selected),
        );
      },
    );
  }
}

class ImageGalleryTile extends StatelessWidget {
  const ImageGalleryTile({
    super.key,
    required this.image,
    this.selected = false,
  });

  final GalleryImage image;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FileThumbnail(
            path: image.path,
            name: image.name,
            fit: BoxFit.cover,
            cacheWidth: 512,
          ),
          if (selected)
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .28),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 3,
                  ),
                ),
              ),
            ),
          if (selected)
            Positioned(
              top: 8,
              left: 8,
              child: CircleAvatar(
                radius: 12,
                backgroundColor: Theme.of(context).colorScheme.primary,
                child: const Icon(Icons.check, size: 16, color: Colors.white),
              ),
            ),
          Positioned(
            right: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                formatBytes(image.size),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FullScreenGalleryViewer extends StatefulWidget {
  const FullScreenGalleryViewer({
    super.key,
    required this.images,
    required this.initialIndex,
    this.onOperation,
  });

  final List<GalleryImage> images;
  final int initialIndex;
  final Future<void> Function(String action, GalleryImage image)? onOperation;

  @override
  State<FullScreenGalleryViewer> createState() =>
      _FullScreenGalleryViewerState();
}

class _FullScreenGalleryViewerState extends State<FullScreenGalleryViewer> {
  late final PageController controller;
  late int index;

  @override
  void initState() {
    super.initState();
    index = widget.initialIndex;
    controller = PageController(initialPage: index);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> shareCurrent() async {
    const channel = MethodChannel('files_image/native');
    final image = widget.images[index];
    if (image.path.startsWith('content://')) {
      await channel.invokeMethod<void>('shareSafDocument', {'uri': image.path});
    } else {
      await SharePlus.instance.share(ShareParams(files: [XFile(image.path)]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.images[index];
    final extension = image.name.contains('.')
        ? image.name.split('.').last.toUpperCase()
        : 'Unknown';
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(image.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(onPressed: shareCurrent, icon: const Icon(Icons.share)),
          PopupMenuButton<String>(
            onSelected: (action) => widget.onOperation?.call(action, image),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'share', child: Text('Share')),
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'copy', child: Text('Copy')),
              PopupMenuItem(value: 'move', child: Text('Move')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
              PopupMenuItem(value: 'details', child: Text('Details')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: controller,
              itemCount: widget.images.length,
              onPageChanged: (value) => setState(() => index = value),
              itemBuilder: (_, pageIndex) {
                final item = widget.images[pageIndex];
                return InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: Center(
                    child: item.path.startsWith('content://')
                        ? FileThumbnail(
                            path: item.path,
                            name: item.name,
                            fit: BoxFit.contain,
                            cacheWidth: 2048,
                          )
                        : Image.file(
                            File(item.path),
                            fit: BoxFit.contain,
                            cacheWidth: 2048,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white70,
                              size: 56,
                            ),
                          ),
                  ),
                );
              },
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: Colors.black87,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatBytes(image.size)} · $extension',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  image.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
