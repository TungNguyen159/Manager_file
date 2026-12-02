import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class StorageVolumeInfo {
  const StorageVolumeInfo({
    required this.id,
    required this.name,
    required this.isPrimary,
    required this.isRemovable,
    required this.mounted,
    required this.state,
    required this.path,
    required this.treeUri,
    required this.directAccess,
    required this.fileAccessGranted,
    required this.androidApiLevel,
    required this.total,
    required this.used,
    required this.available,
  });

  final String id;
  final String name;
  final bool isPrimary;
  final bool isRemovable;
  final bool mounted;
  final String state;
  final String? path;
  final String? treeUri;
  final bool directAccess;
  final bool fileAccessGranted;
  final int androidApiLevel;
  final int total;
  final int used;
  final int available;

  bool get hasCapacity => mounted && total > 0;
  bool get hasFileAccess => directAccess || treeUri != null;
  String? get rootReference => directAccess ? path : treeUri ?? path;

  factory StorageVolumeInfo.fromMap(Map<Object?, Object?> map) {
    return StorageVolumeInfo(
      id: map['id']! as String,
      name: map['name']! as String,
      isPrimary: map['isPrimary']! as bool,
      isRemovable: map['isRemovable']! as bool,
      mounted: map['mounted']! as bool,
      state: map['state']! as String,
      path: map['path'] as String?,
      treeUri: map['treeUri'] as String?,
      directAccess: map['directAccess'] as bool? ?? false,
      fileAccessGranted: map['fileAccessGranted'] as bool? ?? false,
      androidApiLevel: (map['androidApiLevel'] as num?)?.toInt() ?? 30,
      total: (map['totalBytes'] as num?)?.toInt() ?? 0,
      used: (map['usedBytes'] as num?)?.toInt() ?? 0,
      available: (map['availableBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class StorageInfo {
  const StorageInfo({
    required this.total,
    required this.used,
    required this.available,
  });
  final int total;
  final int used;
  final int available;
}

class StorageService {
  static const _channel = MethodChannel('files_image/native');
  static final ValueNotifier<int> volumeChanges = ValueNotifier(0);
  static bool _changeHandlerRegistered = false;

  StorageService() {
    if (_changeHandlerRegistered) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'storageChanged') volumeChanges.value++;
    });
    _changeHandlerRegistered = true;
  }

  Future<List<StorageVolumeInfo>> getStorageVolumes() async {
    try {
      final result = await _channel.invokeListMethod<Object?>(
        'getStorageVolumes',
      );
      return result
              ?.whereType<Map<Object?, Object?>>()
              .map(StorageVolumeInfo.fromMap)
              .toList() ??
          const [];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<String?> requestStorageAccess(String volumeId) async {
    try {
      return await _channel.invokeMethod<String>('requestStorageAccess', {
        'volumeId': volumeId,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<StorageInfo?> getStorageInfo() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getStorageInfo',
      );
      if (result == null) return null;
      return StorageInfo(
        total: (result['totalBytes'] as num).toInt(),
        used: (result['usedBytes'] as num).toInt(),
        available: (result['availableBytes'] as num).toInt(),
      );
    } on PlatformException {
      return null;
    }
  }
}
