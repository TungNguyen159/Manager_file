import 'package:flutter_test/flutter_test.dart';
import 'package:files_image/presentation/bloc/image_gallery_cubit.dart';

void main() {
  test('storage selection preserves existing gallery filters', () {
    const filter = ImageFilter(
      extension: 'png',
      category: 'Large images',
      minimumSize: 5 * 1024 * 1024,
    );

    final combined = filter.copyWith(storageId: 'removable:card-id');

    expect(combined.storageId, 'removable:card-id');
    expect(combined.extension, 'png');
    expect(combined.category, 'Large images');
    expect(combined.minimumSize, 5 * 1024 * 1024);
  });

  test('All extensions clears only the extension filter', () {
    const filter = ImageFilter(extension: 'png', category: 'Large images');

    final cleared = filter.copyWith(clearExtension: true);

    expect(cleared.extension, isNull);
    expect(cleared.category, 'Large images');
  });
}
