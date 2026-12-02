import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../domain/entities/file_item.dart';
import '../../domain/repositories/file_repository.dart';

class LocalFileRepository implements FileRepository {
  static const _channel = MethodChannel('files_image/native');

  static bool _isRestrictedAndroidDirectory(String path) {
    final normalized = path.replaceAll('\\', '/').toLowerCase();
    final segments = normalized
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    for (var index = 0; index < segments.length - 1; index++) {
      if (segments[index] == 'android' &&
          (segments[index + 1] == 'data' || segments[index + 1] == 'obb')) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<List<FileItem>> listDirectory(String path) async {
    if (_isRestrictedAndroidDirectory(path)) {
      throw const FileSystemException(
        'Android data and obb folders are restricted by Android.',
      );
    }
    if (path.startsWith('content://')) {
      final rows = await _channel.invokeListMethod<Object?>(
        'listSafDirectory',
        {'uri': path},
      );
      return (rows ?? const []).whereType<Map<Object?, Object?>>().map((row) {
        return FileItem(
          path: row['uri']! as String,
          name: row['name']! as String,
          isDirectory: row['isDirectory']! as bool,
          size: (row['size'] as num?)?.toInt() ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch(
            (row['modified'] as num?)?.toInt() ?? 0,
          ),
          accessType: 'saf',
        );
      }).toList();
    }
    final directory = Directory(path);
    if (!await directory.exists()) {
      return [];
    }
    final entities = await directory.list(followLinks: false).toList();
    return _mapEntities(entities);
  }

  @override
  Stream<FileItem> listRecursively(String rootPath) async* {
    if (rootPath.startsWith('content://')) {
      final pending = <String>[rootPath];
      final visited = <String>{};
      while (pending.isNotEmpty) {
        final directory = pending.removeLast();
        if (!visited.add(directory)) continue;
        final children = await listDirectory(directory);
        for (final child in children) {
          if (child.isDirectory) {
            pending.add(child.path);
          } else {
            yield child;
          }
        }
      }
      return;
    }

    final directory = Directory(rootPath);
    if (!await directory.exists()) return;
    if (_isRestrictedAndroidDirectory(rootPath)) return;

    final pending = <Directory>[directory];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      if (_isRestrictedAndroidDirectory(current.path)) continue;
      try {
        await for (final entity in current.list(followLinks: false)) {
          if (_isRestrictedAndroidDirectory(entity.path)) continue;
          if (entity is Directory) {
            pending.add(entity);
          } else if (entity is File) {
            final item = await _mapEntity(entity);
            if (item != null) yield item;
          }
        }
      } catch (_) {
        continue;
      }
    }
  }

  @override
  Future<List<FileItem>> search(String rootPath, String query) async {
    if (query.trim().isEmpty) {
      return [];
    }
    final results = <FileItem>[];
    if (rootPath.startsWith('content://')) {
      await for (final item in listRecursively(rootPath)) {
        if (item.name.toLowerCase().contains(query.toLowerCase())) {
          results.add(item);
          if (results.length >= 500) break;
        }
      }
      return results;
    }
    final root = Directory(rootPath);
    if (!await root.exists()) {
      return results;
    }

    await for (final item in listRecursively(rootPath)) {
      if (item.name.toLowerCase().contains(query.toLowerCase())) {
        results.add(item);
      }
      if (results.length >= 500) break;
    }
    return results;
  }

  @override
  Future<Uint8List> readDocument(
    FileItem item, {
    int limit = 1024 * 1024,
  }) async {
    if (item.path.startsWith('content://')) {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'readDocumentBytes',
        {'uri': item.path, 'limit': limit},
      );
      return bytes ?? Uint8List(0);
    }
    final file = File(item.path);
    final stream = file.openRead(0, limit);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  Future<void> createFolder(String parentPath, String name) async {
    if (parentPath.startsWith('content://')) {
      await _channel.invokeMethod<Object?>('createSafFolder', {
        'uri': parentPath,
        'name': name,
      });
      return;
    }
    await Directory(
      '$parentPath${Platform.pathSeparator}$name',
    ).create(recursive: false);
  }

  @override
  Future<void> rename(FileItem item, String name) async {
    if (item.path.startsWith('content://')) {
      await _channel.invokeMethod<Object?>('renameSafDocument', {
        'uri': item.path,
        'name': name,
      });
      return;
    }
    final separator = Platform.pathSeparator;
    final parent = item.path.substring(0, item.path.lastIndexOf(separator));
    final destination = '$parent$separator$name';
    if (item.isDirectory) {
      await Directory(item.path).rename(destination);
    } else {
      await File(item.path).rename(destination);
    }
  }

  @override
  Future<void> delete(FileItem item) async {
    if (item.path.startsWith('content://')) {
      await _channel.invokeMethod<bool>('deleteSafDocument', {
        'uri': item.path,
      });
      return;
    }
    if (item.isDirectory) {
      await Directory(item.path).delete(recursive: true);
    } else {
      await File(item.path).delete();
    }
  }

  @override
  Future<void> copy(
    FileItem item,
    String destinationDirectory, {
    String? destinationName,
    bool replaceExisting = false,
  }) async {
    final name = destinationName ?? item.name;
    if (item.path.startsWith('content://') ||
        destinationDirectory.startsWith('content://')) {
      await _channel.invokeMethod<bool>('copyDocument', {
        'source': item.path,
        'destination': destinationDirectory,
        'name': name,
        'isDirectory': item.isDirectory,
        'move': false,
        'replaceExisting': replaceExisting,
      });
      return;
    }
    final destination = '$destinationDirectory${Platform.pathSeparator}$name';
    final exists =
        await File(destination).exists() ||
        await Directory(destination).exists();
    if (exists && !replaceExisting) {
      throw FileSystemException(
        'A file or folder with that name already exists',
        destination,
      );
    }
    final staging = exists
        ? '$destinationDirectory${Platform.pathSeparator}.$name.copying-${DateTime.now().microsecondsSinceEpoch}'
        : destination;
    if (item.isDirectory) {
      try {
        await _copyDirectory(Directory(item.path), Directory(staging));
      } catch (_) {
        try {
          await Directory(staging).delete(recursive: true);
        } catch (_) {}
        rethrow;
      }
    } else {
      try {
        await File(item.path).copy(staging);
      } catch (_) {
        try {
          await File(staging).delete();
        } catch (_) {}
        rethrow;
      }
    }
    if (exists) {
      final backup =
          '$destinationDirectory${Platform.pathSeparator}.$name.backup-${DateTime.now().microsecondsSinceEpoch}';
      final existingDirectory = await Directory(destination).exists();
      if (existingDirectory) {
        await Directory(destination).rename(backup);
      } else {
        await File(destination).rename(backup);
      }
      try {
        if (item.isDirectory) {
          await Directory(staging).rename(destination);
        } else {
          await File(staging).rename(destination);
        }
      } catch (_) {
        if (existingDirectory) {
          await Directory(backup).rename(destination);
        } else {
          await File(backup).rename(destination);
        }
        rethrow;
      }
      if (existingDirectory) {
        await Directory(backup).delete(recursive: true);
      } else {
        await File(backup).delete();
      }
    }
  }

  @override
  Future<void> move(
    FileItem item,
    String destinationDirectory, {
    String? destinationName,
    bool replaceExisting = false,
  }) async {
    if (item.path.startsWith('content://') ||
        destinationDirectory.startsWith('content://')) {
      await _channel.invokeMethod<bool>('copyDocument', {
        'source': item.path,
        'destination': destinationDirectory,
        'name': destinationName ?? item.name,
        'isDirectory': item.isDirectory,
        'move': true,
        'replaceExisting': replaceExisting,
      });
      return;
    }
    await copy(
      item,
      destinationDirectory,
      destinationName: destinationName,
      replaceExisting: replaceExisting,
    );
    await delete(item);
  }

  Future<List<FileItem>> _mapEntities(List<FileSystemEntity> entities) async {
    final items = <FileItem>[];
    for (final entity in entities) {
      final item = await _mapEntity(entity);
      if (item != null) {
        items.add(item);
      }
    }
    return items;
  }

  Future<FileItem?> _mapEntity(FileSystemEntity entity) async {
    try {
      final stat = await entity.stat();
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      return FileItem(
        path: entity.path,
        name: name,
        isDirectory: stat.type == FileSystemEntityType.directory,
        size: stat.size,
        modified: stat.modified,
        accessType: 'filesystem',
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await destination.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      if (entity is Directory) {
        await _copyDirectory(
          entity,
          Directory('${destination.path}${Platform.pathSeparator}$name'),
        );
      } else if (entity is File) {
        await entity.copy('${destination.path}${Platform.pathSeparator}$name');
      }
    }
  }
}
