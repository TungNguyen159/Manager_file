import 'dart:typed_data';

import '../entities/file_item.dart';

abstract interface class FileRepository {
  Future<List<FileItem>> listDirectory(String path);
  Stream<FileItem> listRecursively(String rootPath);
  Future<List<FileItem>> search(String rootPath, String query);
  Future<Uint8List> readDocument(FileItem item, {int limit = 1024 * 1024});
  Future<void> createFolder(String parentPath, String name);
  Future<void> rename(FileItem item, String name);
  Future<void> delete(FileItem item);
  Future<void> copy(
    FileItem item,
    String destinationDirectory, {
    String? destinationName,
    bool replaceExisting = false,
  });
  Future<void> move(
    FileItem item,
    String destinationDirectory, {
    String? destinationName,
    bool replaceExisting = false,
  });
}
