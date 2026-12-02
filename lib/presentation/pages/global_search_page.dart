import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/formatters.dart';
import '../../core/storage_service.dart';
import '../../domain/entities/file_item.dart';
import '../../domain/repositories/file_repository.dart';
import 'file_browser_page.dart';

class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({
    super.key,
    required this.repository,
    required this.rootPath,
    this.rootPaths = const [],
    this.volumes = const [],
    this.initialQuery = '',
  });
  final FileRepository repository;
  final String rootPath;
  final List<String> rootPaths;
  final List<StorageVolumeInfo> volumes;
  final String initialQuery;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  static const _channel = MethodChannel('files_image/native');
  final controller = TextEditingController();
  List<String> history = [];
  List<FileItem> results = [];
  bool loading = false;
  String category = 'All';
  String sort = 'Name';
  String? searchError;

  @override
  void initState() {
    super.initState();
    controller.text = widget.initialQuery;
    loadHistory();
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        search(widget.initialQuery);
      });
    }
  }

  Future<void> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => history = prefs.getStringList('recent_searches') ?? []);
  }

  Future<void> search(String query) async {
    final value = query.trim();
    if (value.isEmpty) {
      setState(() {
        results = [];
        loading = false;
      });
      return;
    }
    setState(() {
      loading = true;
      searchError = null;
    });
    try {
      final roots = widget.rootPaths.isEmpty
          ? [widget.rootPath]
          : widget.rootPaths;
      final foundByPath = <String, FileItem>{};
      for (final root in roots.toSet()) {
        final remaining = 500 - foundByPath.length;
        if (remaining <= 0) break;
        final matches = await widget.repository.search(root, value);
        final volume = widget.volumes
            .where((entry) => entry.treeUri == root || entry.path == root)
            .firstOrNull;
        for (final item in matches.take(remaining)) {
          foundByPath[item.path] = volume == null
              ? item
              : item.withStorage(volume.id, volume.name);
        }
      }
      var found = foundByPath.values.toList();
      found = found.where((item) => _matchesCategory(item)).toList();
      found.sort(
        (a, b) => sort == 'Largest'
            ? b.size.compareTo(a.size)
            : sort == 'Newest'
            ? b.modified.compareTo(a.modified)
            : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      setState(() {
        results = found;
        loading = false;
      });

      final prefs = await SharedPreferences.getInstance();
      history.remove(value);
      history.insert(0, value);
      history = history.take(10).toList();
      await prefs.setStringList('recent_searches', history);
    } catch (_) {
      setState(() {
        loading = false;
        searchError = 'Search failed. Check storage access and try again.';
      });
    }
  }

  bool _matchesCategory(FileItem item) {
    if (category == 'All') {
      return true;
    }
    final name = item.name.toLowerCase();
    if (category == 'Images') {
      return RegExp(r'\.(jpg|jpeg|png|webp|gif|heic|bmp)$').hasMatch(name);
    }
    if (category == 'Videos') {
      return RegExp(r'\.(mp4|mkv|mov|avi|webm)$').hasMatch(name);
    }
    if (category == 'Audio') {
      return RegExp(r'\.(mp3|wav|m4a|aac|flac)$').hasMatch(name);
    }
    if (category == 'Documents') {
      return RegExp(r'\.(pdf|doc|docx|txt|xls|xlsx|ppt|pptx)$').hasMatch(name);
    }
    return item.isDirectory;
  }

  Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('recent_searches');
    setState(() => history.clear());
  }

  Future<void> _openResult(FileItem item) async {
    try {
      if (item.path.startsWith('content://')) {
        await _channel.invokeMethod<void>('openSafDocument', {
          'uri': item.path,
        });
      } else {
        await OpenFilex.open(item.path);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open this file: $error')),
      );
    }
  }

  void _openDirectory(FileItem item) {
    final volume = widget.volumes
        .where(
          (entry) =>
              entry.id == item.storageId &&
              (entry.path != null || entry.treeUri != null),
        )
        .firstOrNull;
    if (volume == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FileBrowserPage(
          repository: widget.repository,
          initialPath: item.path,
          volume: volume,
          volumes: widget.volumes,
        ),
      ),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Search files'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) => setState(() => sort = value),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'Name', child: Text('Name')),
              PopupMenuItem(value: 'Largest', child: Text('Largest')),
              PopupMenuItem(value: 'Newest', child: Text('Newest')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: controller,
              onSubmitted: search,
              decoration: InputDecoration(
                hintText: 'Search filename',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  onPressed: () {
                    controller.clear();
                    setState(() => results.clear());
                  },
                  icon: const Icon(Icons.clear),
                ),
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children:
                  ['All', 'Images', 'Videos', 'Audio', 'Documents', 'Folders']
                      .map(
                        (value) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Text(value),
                            selected: category == value,
                            onSelected: (_) {
                              setState(() => category = value);
                              search(controller.text);
                            },
                          ),
                        ),
                      )
                      .toList(),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : searchError != null
                ? Center(child: Text(searchError!))
                : controller.text.isEmpty && results.isEmpty
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (history.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Recent searches',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                              TextButton(
                                onPressed: clearHistory,
                                child: const Text('Clear'),
                              ),
                            ],
                          ),
                        ),
                      if (history.isNotEmpty)
                        Expanded(
                          child: ListView(
                            children: history
                                .map(
                                  (query) => ListTile(
                                    leading: const Icon(Icons.history),
                                    title: Text(query),
                                    trailing: const Icon(Icons.north_west),
                                    onTap: () {
                                      controller.text = query;
                                      search(query);
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        )
                      else
                        const Expanded(
                          child: Center(child: Text('Search by filename')),
                        ),
                    ],
                  )
                : results.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search_off, size: 48),
                        SizedBox(height: 8),
                        Text('No matching files'),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: results.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = results[index];
                      return ListTile(
                        onTap: () => item.isDirectory
                            ? _openDirectory(item)
                            : _openResult(item),
                        leading: Icon(
                          item.isDirectory
                              ? Icons.folder
                              : Icons.insert_drive_file_outlined,
                        ),
                        title: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item.isDirectory
                              ? item.path
                              : '${formatBytes(item.size)} · ${item.path}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
