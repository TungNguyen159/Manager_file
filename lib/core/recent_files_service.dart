import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class RecentFileEntry {
  const RecentFileEntry({
    required this.path,
    required this.name,
    required this.storageId,
    required this.storageName,
    required this.openedAt,
  });

  final String path;
  final String name;
  final String storageId;
  final String storageName;
  final DateTime openedAt;

  factory RecentFileEntry.fromMap(Map<String, dynamic> map) => RecentFileEntry(
    path: map['path'] as String,
    name: map['name'] as String,
    storageId: map['storageId'] as String,
    storageName: map['storageName'] as String,
    openedAt: DateTime.parse(map['openedAt'] as String),
  );

  Map<String, dynamic> toMap() => {
    'path': path,
    'name': name,
    'storageId': storageId,
    'storageName': storageName,
    'openedAt': openedAt.toIso8601String(),
  };
}

class RecentFilesService {
  static const _key = 'recent_file_entries';

  Future<List<RecentFileEntry>> getAll() async {
    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(_key) ?? const [];
    return values
        .map((value) {
          try {
            return RecentFileEntry.fromMap(
              jsonDecode(value) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<RecentFileEntry>()
        .toList();
  }

  Future<void> record(RecentFileEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = await getAll();
    entries.removeWhere((saved) => saved.path == entry.path);
    entries.insert(0, entry);
    await prefs.setStringList(
      _key,
      entries.take(50).map((value) => jsonEncode(value.toMap())).toList(),
    );
  }

  Future<void> remove(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = await getAll();
    entries.removeWhere((entry) => entry.path == path);
    await prefs.setStringList(
      _key,
      entries.map((value) => jsonEncode(value.toMap())).toList(),
    );
  }
}
