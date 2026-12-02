import 'package:flutter/material.dart';

import '../domain/entities/file_item.dart';
import '../presentation/widgets/file_thumbnail.dart';

class FileCategory {
  const FileCategory(this.name, this.icon);

  final String name;
  final IconData icon;

  bool includes(FileItem item) {
    final name = item.name.toLowerCase();
    final path = item.path.toLowerCase().replaceAll('\\', '/');
    final extension = name.contains('.') ? name.split('.').last : '';
    switch (this.name) {
      case 'Downloads':
        return path
                .split('/')
                .any(
                  (segment) => segment == 'download' || segment == 'downloads',
                ) ||
            path.contains('%3adownload') ||
            path.contains('%2fdownload%2f');
      case 'Images':
        return isImageFile(name);
      case 'Videos':
        return isVideoFile(name) || isVidFile(name);
      case 'Audio':
        return RegExp(r'\.(mp3|wav|m4a|aac|flac|ogg)$').hasMatch(name);
      case 'Documents':
        return RegExp(
          r'\.(pdf|doc|docx|txt|rtf|xls|xlsx|ppt|pptx|csv)$',
        ).hasMatch(name);
      case 'Apps':
        return extension == 'apk' || extension == 'xapk';
      default:
        return false;
    }
  }
}

const fileCategories = <FileCategory>[
  FileCategory('Downloads', Icons.download_outlined),
  FileCategory('Images', Icons.image_outlined),
  FileCategory('Videos', Icons.video_library_outlined),
  FileCategory('Audio', Icons.music_note_outlined),
  FileCategory('Documents', Icons.description_outlined),
  FileCategory('Apps', Icons.android_outlined),
];
