import 'package:get_it/get_it.dart';

import 'data/repositories/local_file_repository.dart';
import 'data/repositories/photo_manager_image_repository.dart';
import 'domain/repositories/file_repository.dart';
import 'domain/repositories/image_repository.dart';
import 'core/storage_service.dart';
import 'presentation/bloc/image_gallery_cubit.dart';

final getIt = GetIt.instance;

void configureDependencies() {
  getIt.registerLazySingleton<ImageRepository>(
    () => PhotoManagerImageRepository(),
  );
  getIt.registerLazySingleton<FileRepository>(() => LocalFileRepository());
  getIt.registerLazySingleton(() => StorageService());
  getIt.registerFactory(
    () => ImageGalleryCubit(getIt<ImageRepository>(), getIt<StorageService>()),
  );
}
