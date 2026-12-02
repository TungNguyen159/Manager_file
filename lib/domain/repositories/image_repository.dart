import '../entities/image_item.dart';

abstract interface class ImageRepository {
  Future<bool> requestPermission();
  Future<List<ImageItem>> getImages();
  Future<bool> deleteImages(List<ImageItem> images);
}
