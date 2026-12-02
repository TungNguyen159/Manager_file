# Files

A Flutter file manager with a single home dashboard, internal/removable storage discovery, SAF-backed browsing, file operations, search, recent files, and image thumbnails.

## Requirements

- Flutter 3.32 or newer and Dart 3.8 or newer
- Android SDK 36
- Android NDK 27.0.12077973

## Run

```powershell
flutter pub get
flutter run
```

The app reads volume names, mount states, and capacity through Android `StorageManager` and `StatFs`. Internal storage browsing requests the Android-version-appropriate permission when the user opens it. On Android 5 and 6, removable volumes are derived from app-specific external directories and use the legacy storage permission. On Android 7 and later, removable storage is not treated as accessible just because it was detected: when no valid root grant exists, the app opens Android's Storage Access Framework at the selected card root and persists the root tree URI. Android requires this one-time user authorization for full removable-volume access; it is not repeated while the persisted grant remains valid. SAF grants only the selected volume tree; excluded system areas such as `Android/data` remain inaccessible.

The home dashboard combines recent files, device-derived category sizes, collections, and detected storage volumes. Category scans include only mounted storage locations for which the app currently has access; scans can take time on large volumes. The Clean up and Share tools remain available from the dashboard menu rather than as navigation tabs.

The folder browser uses the shared thumbnail widget for image files, SAF content URIs, and supported local video thumbnails. Image-heavy folders switch to a two-column grid; tapping an image opens a zoomable, swipeable viewer. Thumbnail data is reduced in size and cached in Flutter's image cache, while SAF thumbnails use a bounded in-memory cache. SAF grants only the selected directory tree; excluded system areas such as `Android/data` remain inaccessible.

Storage cards refresh when Android reports media mounted, removed, ejected, or when the app returns to the foreground. The destination picker stays inside the app and can switch between accessible volumes, browse folders, and create a destination folder. File transfers stream through filesystem or SAF APIs; moves delete the source only after a completed copy. Existing-name conflicts offer Replace, Keep Both, or Skip, and folder copies prune cycles and report failures. Starred files and Safe Folder are not implemented and are not presented as functional collections.

## Google Play Storage Access

`MANAGE_EXTERNAL_STORAGE` is declared because broad internal file management is a core function of this app. Google Play restricts this permission to qualifying core use cases and requires a permission declaration and review. Before publishing, complete the Play Console All files access declaration and explain why SAF or media-specific permissions are insufficient for the app's advertised file-manager functionality. Do not request broad access for unrelated features. MicroSD access uses SAF where possible and does not rely on the broad permission as proof of a user's grant.

## Validation

```powershell
dart format lib
flutter analyze
flutter test
flutter build apk --debug
```
