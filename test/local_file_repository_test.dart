import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:files_image/data/repositories/local_file_repository.dart';

void main() {
  late Directory root;
  late LocalFileRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('files_image_test_');
    repository = LocalFileRepository();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('copy preserves source and writes a real destination file', () async {
    final sourceDirectory = Directory('${root.path}/source')..createSync();
    final destinationDirectory = Directory('${root.path}/destination')
      ..createSync();
    final source = File('${sourceDirectory.path}/sample.txt')
      ..writeAsStringSync('content');
    final item = (await repository.listDirectory(sourceDirectory.path)).single;

    await repository.copy(item, destinationDirectory.path);

    expect(await source.readAsString(), 'content');
    expect(
      await File('${destinationDirectory.path}/sample.txt').readAsString(),
      'content',
    );
  });

  test('move transfers a real file and removes its original', () async {
    final sourceDirectory = Directory('${root.path}/source')..createSync();
    final destinationDirectory = Directory('${root.path}/destination')
      ..createSync();
    final source = File('${sourceDirectory.path}/sample.txt')
      ..writeAsStringSync('content');
    final item = (await repository.listDirectory(sourceDirectory.path)).single;

    await repository.move(item, destinationDirectory.path);

    expect(await source.exists(), isFalse);
    expect(
      await File('${destinationDirectory.path}/sample.txt').readAsString(),
      'content',
    );
  });

  test(
    'copy rejects conflicts unless replacement is explicitly requested',
    () async {
      final sourceDirectory = Directory('${root.path}/source')..createSync();
      final destinationDirectory = Directory('${root.path}/destination')
        ..createSync();
      final source = File('${sourceDirectory.path}/sample.txt')
        ..writeAsStringSync('new content');
      final target = File('${destinationDirectory.path}/sample.txt')
        ..writeAsStringSync('keep existing');
      final item = (await repository.listDirectory(
        sourceDirectory.path,
      )).single;

      await expectLater(
        repository.copy(item, destinationDirectory.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(await target.readAsString(), 'keep existing');

      await repository.copy(
        item,
        destinationDirectory.path,
        replaceExisting: true,
      );
      expect(await target.readAsString(), 'new content');
      expect(await source.readAsString(), 'new content');
    },
  );

  test('failed copy leaves the original source intact', () async {
    final sourceDirectory = Directory('${root.path}/source')..createSync();
    final source = File('${sourceDirectory.path}/sample.txt')
      ..writeAsStringSync('content');
    final item = (await repository.listDirectory(sourceDirectory.path)).single;

    await expectLater(
      repository.copy(item, '${root.path}/missing-destination'),
      throwsA(isA<FileSystemException>()),
    );
    expect(await source.readAsString(), 'content');
  });

  test('restricted Android data and obb directories are rejected', () async {
    await expectLater(
      repository.listDirectory('/storage/emulated/0/Android/data'),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(
      repository.listDirectory('/storage/emulated/0/Android/obb'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('.vid bytes and extension survive copy and move', () async {
    final sourceDirectory = Directory('${root.path}/source')..createSync();
    final destinationDirectory = Directory('${root.path}/destination')
      ..createSync();
    final source = File('${sourceDirectory.path}/recording.VID')
      ..writeAsBytesSync([1, 2, 3, 4, 250, 251, 252]);
    final item = (await repository.listDirectory(sourceDirectory.path)).single;

    expect(item.name, 'recording.VID');
    expect(item.accessType, 'filesystem');
    expect(await repository.readDocument(item), [1, 2, 3, 4, 250, 251, 252]);

    await repository.copy(item, destinationDirectory.path);
    final copied = File('${destinationDirectory.path}/recording.VID');
    expect(copied.path.toLowerCase().endsWith('.vid'), isTrue);
    expect(await copied.readAsBytes(), [1, 2, 3, 4, 250, 251, 252]);
    expect(await source.readAsBytes(), [1, 2, 3, 4, 250, 251, 252]);

    Directory('${root.path}/moved').createSync();
    await repository.move(item, '${root.path}/moved');
    expect(await File('${root.path}/moved/recording.VID').readAsBytes(), [
      1,
      2,
      3,
      4,
      250,
      251,
      252,
    ]);
    expect(await source.exists(), isFalse);
  });

  test('recursive listing returns files from nested folders', () async {
    final nested = Directory('${root.path}/Pictures/Trips')
      ..createSync(recursive: true);
    final image = File('${nested.path}/photo.jpg')..writeAsBytesSync([1, 2, 3]);
    File('${root.path}/readme.txt').writeAsStringSync('text');

    final files = await repository.listRecursively(root.path).toList();

    expect(
      files.map((item) => item.path.replaceAll('\\', '/')),
      contains(image.path.replaceAll('\\', '/')),
    );
    expect(files, hasLength(2));
    expect(files.every((item) => !item.isDirectory), isTrue);
  });
}
