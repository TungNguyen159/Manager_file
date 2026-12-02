import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/recent_files_service.dart';
import '../widgets/file_thumbnail.dart';

class RecentFilesPage extends StatefulWidget {
  const RecentFilesPage({super.key});

  @override
  State<RecentFilesPage> createState() => _RecentFilesPageState();
}

class _RecentFilesPageState extends State<RecentFilesPage> {
  static const _channel = MethodChannel('files_image/native');
  final service = RecentFilesService();
  List<RecentFileEntry> entries = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final value = await service.getAll();
    if (mounted) {
      setState(() {
        entries = value;
        loading = false;
      });
    }
  }

  Future<void> open(RecentFileEntry entry) async {
    try {
      if (entry.path.startsWith('content://')) {
        await _channel.invokeMethod<void>('openSafDocument', {
          'uri': entry.path,
        });
      } else {
        await OpenFilex.open(entry.path);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open this file: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recent files')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : entries.isEmpty
        ? const Center(child: Text('No recently opened files'))
        : ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = entries[index];
              return ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: FileThumbnail(
                      path: entry.path,
                      name: entry.name,
                      cacheWidth: 256,
                      iconSize: 24,
                    ),
                  ),
                ),
                title: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${entry.storageName} · ${entry.path}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(entry),
              );
            },
          ),
  );
}
