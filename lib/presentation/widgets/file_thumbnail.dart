import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _nativeChannel = MethodChannel('files_image/native');
final _nativeThumbnailCache = <String, Future<Uint8List?>>{};

bool isImageFile(String name) => RegExp(
  r'\.(jpg|jpeg|png|webp|gif|heic|bmp)$',
  caseSensitive: false,
).hasMatch(name);

bool isVideoFile(String name) =>
    RegExp(r'\.(mp4|mkv|mov|avi|webm)$', caseSensitive: false).hasMatch(name);

bool isVidFile(String name) =>
    RegExp(r'\.vid$', caseSensitive: false).hasMatch(name);

IconData fileTypeIcon(String name) {
  final extension = name.split('.').last.toLowerCase();
  if (isImageFile(name)) return Icons.image_outlined;
  if (isVideoFile(name)) return Icons.video_file_outlined;
  if (isVidFile(name)) return Icons.insert_drive_file_outlined;
  if (RegExp(r'\.(mp3|wav|m4a|aac|flac|ogg)$').hasMatch(name)) {
    return Icons.audio_file_outlined;
  }
  if (extension == 'pdf') return Icons.picture_as_pdf_outlined;
  if (RegExp(r'\.(zip|rar|7z|tar|gz)$').hasMatch(name)) {
    return Icons.archive_outlined;
  }
  if (RegExp(r'\.(apk|xapk)$').hasMatch(name)) {
    return Icons.android_outlined;
  }
  if (RegExp(r'\.(doc|docx|txt|rtf|xls|xlsx|ppt|pptx)$').hasMatch(name)) {
    return Icons.description_outlined;
  }
  return Icons.insert_drive_file_outlined;
}

class FileThumbnail extends StatelessWidget {
  const FileThumbnail({
    super.key,
    required this.path,
    required this.name,
    this.fit = BoxFit.cover,
    this.cacheWidth = 512,
    this.iconSize = 34,
  });

  final String path;
  final String name;
  final BoxFit fit;
  final int cacheWidth;
  final double iconSize;

  static Future<Uint8List?> _loadNativeThumbnail(
    String key,
    String method,
    Map<String, Object> arguments,
  ) {
    final existing = _nativeThumbnailCache.remove(key);
    if (existing != null) {
      _nativeThumbnailCache[key] = existing;
      return existing;
    }

    final future = _nativeChannel
        .invokeMethod<Uint8List>(method, arguments)
        .catchError((Object _) => null);
    _nativeThumbnailCache[key] = future;
    if (_nativeThumbnailCache.length > 120) {
      _nativeThumbnailCache.remove(_nativeThumbnailCache.keys.first);
    }
    return future;
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Center(
      child: Icon(
        fileTypeIcon(name),
        size: iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    if (isVideoFile(name) && !path.startsWith('content://')) {
      return FutureBuilder<Uint8List?>(
        future: _loadNativeThumbnail('$path#$cacheWidth', 'getFileThumbnail', {
          'path': path,
          'size': cacheWidth,
        }),
        builder: (context, snapshot) => snapshot.data == null
            ? fallback
            : Image.memory(
                snapshot.data!,
                fit: fit,
                errorBuilder: (_, _, _) => fallback,
              ),
      );
    }
    if (path.startsWith('content://') &&
        (isImageFile(name) || isVideoFile(name))) {
      return FutureBuilder<Uint8List?>(
        future: _loadNativeThumbnail('$path#$cacheWidth', 'getSafThumbnail', {
          'uri': path,
          'size': cacheWidth,
        }),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Container(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          if (snapshot.data == null) return fallback;
          return Image.memory(
            snapshot.data!,
            fit: fit,
            errorBuilder: (_, _, _) => fallback,
          );
        },
      );
    }
    return Image.file(
      File(path),
      fit: fit,
      cacheWidth: cacheWidth,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
