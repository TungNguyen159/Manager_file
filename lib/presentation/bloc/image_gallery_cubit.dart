import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/storage_service.dart';
import '../../domain/entities/image_item.dart';
import '../../domain/repositories/image_repository.dart';

class ImageFilter extends Equatable {
  const ImageFilter({
    this.search = '',
    this.extension,
    this.category = 'All images',
    this.minimumSize,
    this.maximumSize,
    this.storageId = 'all',
  });

  final String search;
  final String? extension;
  final String category;
  final int? minimumSize;
  final int? maximumSize;
  final String storageId;

  ImageFilter copyWith({
    String? search,
    String? extension,
    String? category,
    int? minimumSize,
    int? maximumSize,
    String? storageId,
    bool clearExtension = false,
    bool clearMinimumSize = false,
    bool clearMaximumSize = false,
  }) {
    return ImageFilter(
      search: search ?? this.search,
      extension: clearExtension ? null : extension ?? this.extension,
      category: category ?? this.category,
      minimumSize: clearMinimumSize ? null : minimumSize ?? this.minimumSize,
      maximumSize: clearMaximumSize ? null : maximumSize ?? this.maximumSize,
      storageId: storageId ?? this.storageId,
    );
  }

  @override
  List<Object?> get props => [
    search,
    extension,
    category,
    minimumSize,
    maximumSize,
    storageId,
  ];
}

class ImageGalleryState extends Equatable {
  const ImageGalleryState({
    required this.all,
    required this.visible,
    required this.filter,
    required this.sort,
    this.loading = false,
    this.permissionDenied = false,
    this.volumes = const [],
  });

  final List<ImageItem> all;
  final List<ImageItem> visible;
  final ImageFilter filter;
  final String sort;
  final bool loading;
  final bool permissionDenied;
  final List<StorageVolumeInfo> volumes;

  @override
  List<Object?> get props => [
    all,
    visible,
    filter,
    sort,
    loading,
    permissionDenied,
    volumes,
  ];
}

class ImageGalleryCubit extends Cubit<ImageGalleryState> {
  ImageGalleryCubit(this.repository, this.storageService)
    : super(
        const ImageGalleryState(
          all: [],
          visible: [],
          filter: ImageFilter(),
          sort: 'Newest first',
          loading: true,
        ),
      );

  final ImageRepository repository;
  final StorageService storageService;

  Future<void> load() async {
    final volumes = await storageService.getStorageVolumes();
    emit(
      ImageGalleryState(
        all: state.all,
        visible: state.visible,
        filter: state.filter,
        sort: state.sort,
        loading: true,
        volumes: volumes,
      ),
    );
    final permitted = await repository.requestPermission();
    if (!permitted) {
      emit(
        ImageGalleryState(
          all: const [],
          visible: const [],
          filter: state.filter,
          sort: state.sort,
          permissionDenied: true,
          volumes: volumes,
        ),
      );
      return;
    }
    final sourceImages = await repository.getImages();
    final images = sourceImages.map((image) {
      final matchingVolumes =
          volumes.where((candidate) {
            final root = candidate.rootReference;
            return root != null &&
                (image.path == root || image.path.startsWith('$root/'));
          }).toList()..sort(
            (a, b) => (b.rootReference?.length ?? 0).compareTo(
              a.rootReference?.length ?? 0,
            ),
          );
      return image.withStorage(matchingVolumes.firstOrNull?.id);
    }).toList();
    emit(
      ImageGalleryState(
        all: images,
        visible: images,
        filter: state.filter,
        sort: state.sort,
        volumes: volumes,
      ),
    );
    applyFilter(state.filter, state.sort);
  }

  void applyFilter(ImageFilter filter, [String? sort]) {
    var result = state.all.where((item) {
      final matchesSearch = item.name.toLowerCase().contains(
        filter.search.toLowerCase(),
      );
      final matchesExtension =
          filter.extension == null ||
          item.extension == filter.extension!.toLowerCase();
      final matchesMinimum =
          filter.minimumSize == null || item.size >= filter.minimumSize!;
      final matchesMaximum =
          filter.maximumSize == null || item.size <= filter.maximumSize!;
      final matchesStorage =
          filter.storageId == 'all' || item.storageId == filter.storageId;
      var matchesCategory = true;
      if (filter.category == 'Large images') {
        matchesCategory = item.size > 5 * 1024 * 1024;
      }
      if (filter.category == 'Very large images') {
        matchesCategory = item.size > 10 * 1024 * 1024;
      }
      if (filter.category == 'Small images') {
        matchesCategory = item.size < 1024 * 1024;
      }
      if (filter.category == 'Recently added') {
        matchesCategory = item.modified.isAfter(
          DateTime.now().subtract(const Duration(days: 30)),
        );
      }
      if (filter.category == 'Screenshots') {
        matchesCategory =
            item.name.toLowerCase().contains('screenshot') ||
            item.path.toLowerCase().contains('/screenshots/');
      }
      return matchesSearch &&
          matchesExtension &&
          matchesMinimum &&
          matchesMaximum &&
          matchesStorage &&
          matchesCategory;
    }).toList();

    final selectedSort = sort ?? state.sort;
    switch (selectedSort) {
      case 'Name A-Z':
        result.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case 'Name Z-A':
        result.sort(
          (a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()),
        );
      case 'Largest file first':
        result.sort((a, b) => b.size.compareTo(a.size));
      case 'Smallest file first':
        result.sort((a, b) => a.size.compareTo(b.size));
      case 'Oldest first':
        result.sort((a, b) => a.modified.compareTo(b.modified));
      default:
        result.sort((a, b) => b.modified.compareTo(a.modified));
    }
    emit(
      ImageGalleryState(
        all: state.all,
        visible: result,
        filter: filter,
        sort: selectedSort,
        volumes: state.volumes,
      ),
    );
  }

  Future<bool> delete(List<ImageItem> items) async {
    final deleted = await repository.deleteImages(items);
    if (deleted) await load();
    return deleted;
  }

  Future<bool> deleteOne(ImageItem item) async => delete([item]);
}
