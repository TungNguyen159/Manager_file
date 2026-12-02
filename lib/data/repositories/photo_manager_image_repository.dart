import 'dart:io';

import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../domain/entities/image_item.dart';
import '../../domain/repositories/image_repository.dart';

class PhotoManagerImageRepository implements ImageRepository {
  @override
  Future<bool> requestPermission() async {
    final status = await Permission.photos.request();
    if (status.isGranted) return true;

    final state = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.image,
          mediaLocation: false,
        ),
      ),
    );
    return state.isAuth;
  }

  @override
  Future<List<ImageItem>> getImages() async {
    final allowed = await requestPermission();
    if (!allowed) return const [];

    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.image,
      filterOption: FilterOptionGroup(
        imageOption: const FilterOption(
          needTitle: true,
          sizeConstraint: SizeConstraint(ignoreSize: true),
        ),
      ),
    );

    final List<ImageItem> items = [];
    for (final album in albums) {
      final assets = await album.getAssetListPaged(page: 0, size: 1000);
      for (final asset in assets) {
        final file = await asset.file;
        if (file == null) continue;
        final metadata = await file.stat();
        final name = asset.title ?? file.uri.pathSegments.last;
        final extension = name.contains('.')
            ? name.split('.').last.toLowerCase()
            : '';
        items.add(
          ImageItem(
            id: asset.id,
            name: name,
            path: file.path,
            width: asset.width,
            height: asset.height,
            size: metadata.size,
            modified: metadata.modified,
            extension: extension,
          ),
        );
      }
    }

    final unique = <String, ImageItem>{};
    for (final item in items) {
      unique[item.id] = item;
    }
    return unique.values.toList();
  }

  @override
  Future<bool> deleteImages(List<ImageItem> images) async {
    final deleted = await PhotoManager.editor.deleteWithIds(
      images.map((item) => item.id).toList(),
    );
    if (deleted.isNotEmpty) return true;

    for (final image in images) {
      try {
        await File(image.path).delete();
      } catch (_) {}
    }
    return true;
  }
}
