import 'package:equatable/equatable.dart';

class ImageItem extends Equatable {
  const ImageItem({
    required this.id,
    required this.name,
    required this.path,
    required this.width,
    required this.height,
    required this.size,
    required this.modified,
    required this.extension,
    this.storageId,
  });

  final String id;
  final String name;
  final String path;
  final int width;
  final int height;
  final int size;
  final DateTime modified;
  final String extension;
  final String? storageId;

  ImageItem withStorage(String? value) => ImageItem(
    id: id,
    name: name,
    path: path,
    width: width,
    height: height,
    size: size,
    modified: modified,
    extension: extension,
    storageId: value,
  );

  @override
  List<Object?> get props => [
    id,
    name,
    path,
    width,
    height,
    size,
    modified,
    extension,
    storageId,
  ];
}
