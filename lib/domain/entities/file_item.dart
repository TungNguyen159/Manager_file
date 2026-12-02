import 'package:equatable/equatable.dart';

class FileItem extends Equatable {
  const FileItem({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
    this.storageId,
    this.storageName,
    this.accessType = 'filesystem',
  });
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  final String? storageId;
  final String? storageName;
  final String accessType;

  FileItem withStorage(String id, String name) => FileItem(
    path: path,
    name: this.name,
    isDirectory: isDirectory,
    size: size,
    modified: modified,
    storageId: id,
    storageName: name,
    accessType: accessType,
  );

  @override
  List<Object?> get props => [
    path,
    name,
    isDirectory,
    size,
    modified,
    storageId,
    storageName,
    accessType,
  ];
}
