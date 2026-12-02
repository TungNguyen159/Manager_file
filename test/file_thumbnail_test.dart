import 'package:flutter/material.dart';
import 'package:files_image/core/file_categories.dart';
import 'package:files_image/domain/entities/file_item.dart';
import 'package:files_image/presentation/widgets/file_thumbnail.dart';
import 'package:files_image/presentation/widgets/image_gallery_grid.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('file type detection distinguishes image and non-image files', () {
    expect(isImageFile('photo.JPEG'), isTrue);
    expect(isImageFile('cover.webp'), isTrue);
    expect(isImageFile('movie.mp4'), isFalse);
    expect(isVideoFile('movie.MKV'), isTrue);
    expect(isVideoFile('report.pdf'), isFalse);
  });

  testWidgets('shared image tile hides file name and shows size', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ImageGalleryTile(
            image: GalleryImage(
              id: '1',
              path: '/missing/photo.jpg',
              name: 'photo.jpg',
              size: 850000,
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('KB'), findsOneWidget);
    expect(find.text('photo.jpg'), findsNothing);
  });

  test('.vid files are recognized by the Videos category', () {
    const videoCategory = FileCategory('Videos', Icons.video_library_outlined);
    final vid = FileItem(
      path: '/storage/Movies/clip.VID',
      name: 'clip.VID',
      isDirectory: false,
      size: 123,
      modified: DateTime(2026),
    );

    expect(isVidFile(vid.name), isTrue);
    expect(videoCategory.includes(vid), isTrue);
  });

  test('.vid files are generic files and are never image thumbnails', () {
    expect(isVidFile('recording.VID'), isTrue);
    expect(isImageFile('recording.vid'), isFalse);
    expect(isVideoFile('recording.vid'), isFalse);
    expect(fileTypeIcon('recording.vid'), Icons.insert_drive_file_outlined);
  });

  test('category matching only includes files of the requested type', () {
    const imageCategory = FileCategory('Images', Icons.image_outlined);
    const documentCategory = FileCategory(
      'Documents',
      Icons.description_outlined,
    );
    final image = FileItem(
      path: '/storage/Pictures/photo.png',
      name: 'photo.png',
      isDirectory: false,
      size: 12,
      modified: DateTime(2026),
    );
    final pdf = FileItem(
      path: '/storage/Docs/report.pdf',
      name: 'report.pdf',
      isDirectory: false,
      size: 50,
      modified: DateTime(2026),
    );

    expect(imageCategory.includes(image), isTrue);
    expect(imageCategory.includes(pdf), isFalse);
    expect(documentCategory.includes(pdf), isTrue);
    expect(documentCategory.includes(image), isFalse);
  });
}
