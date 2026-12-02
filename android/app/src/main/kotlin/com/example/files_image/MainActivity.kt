package com.example.files_image

import android.app.Activity
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.net.Uri
import android.os.Build
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.ThumbnailUtils
import android.util.Size
import android.provider.DocumentsContract
import android.database.Cursor
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private var accessResult: MethodChannel.Result? = null
    private var pendingVolumeId: String? = null
    private var pendingVolumeUuid: String? = null
    private val treePickerRequestCode = 4107
    private val transferExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var mediaReceiverRegistered = false
    private val mediaReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            channel.invokeMethod("storageChanged", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "files_image/native")
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStorageVolumes" -> result.success(getStorageVolumes())
                    "requestStorageAccess" -> {
                        val volumeId = call.argument<String>("volumeId")
                        if (volumeId == null) {
                            result.error("invalid_volume", "A volume id is required", null)
                        } else {
                            requestStorageAccess(volumeId, result)
                        }
                    }
                    "listSafDirectory" -> runSafCall(result) {
                        listSafDirectory(call.argument<String>("uri")!!)
                    }
                    "readDocumentBytes" -> runSafCall(result) {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        val limit = call.argument<Int>("limit") ?: 1024 * 1024
                        contentResolver.openInputStream(uri)?.use { stream ->
                            val buffer = ByteArray(minOf(limit, 1024 * 1024))
                            val bytesRead = stream.read(buffer)
                            if (bytesRead <= 0) ByteArray(0) else buffer.copyOf(bytesRead)
                        } ?: throw IOException("Could not read SAF document")
                    }
                    "getSafThumbnail" -> runSafCall(result) {
                        getSafThumbnail(
                            call.argument<String>("uri")!!,
                            call.argument<Int>("size") ?: 512
                        )
                    }
                    "getFileThumbnail" -> runSafCall(result) {
                        getFileThumbnail(
                            call.argument<String>("path")!!,
                            call.argument<Int>("size") ?: 512
                        )
                    }
                    "createSafFolder" -> runSafCall(result) {
                        val parent = Uri.parse(call.argument<String>("uri")!!)
                        val name = call.argument<String>("name")!!
                        val created = DocumentsContract.createDocument(contentResolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, name)
                        mapOf("uri" to created?.toString())
                    }
                    "renameSafDocument" -> runSafCall(result) {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        val name = call.argument<String>("name")!!
                        mapOf("uri" to DocumentsContract.renameDocument(contentResolver, uri, name)?.toString())
                    }
                    "deleteSafDocument" -> runSafCall(result) {
                        DocumentsContract.deleteDocument(contentResolver, Uri.parse(call.argument<String>("uri")!!))
                        true
                    }
                    "openSafDocument" -> runSafCall(result) {
                        openSafDocument(call.argument<String>("uri")!!, false)
                        true
                    }
                    "shareSafDocument" -> runSafCall(result) {
                        openSafDocument(call.argument<String>("uri")!!, true)
                        true
                    }
                    "shareSafDocuments" -> runSafCall(result) {
                        shareSafDocuments(call.argument<List<String>>("uris") ?: emptyList())
                        true
                    }
                    "copyDocument" -> runDocumentTransfer(call, result)
                    else -> result.notImplemented()
                }
            }
            registerMediaReceiver()
    }

    private fun runSafCall(result: MethodChannel.Result, block: () -> Any?) {
        try {
            result.success(block())
        } catch (error: Exception) {
            reportSafError(result, error)
        }
    }

    private fun runDocumentTransfer(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result
    ) {
        val source = call.argument<String>("source")
        val destination = call.argument<String>("destination")
        val name = call.argument<String>("name")
        if (source == null || destination == null || name == null) {
            result.error("invalid_transfer", "Source, destination, and name are required", null)
            return
        }
        val isDirectory = call.argument<Boolean>("isDirectory") ?: false
        val move = call.argument<Boolean>("move") == true
        val replace = call.argument<Boolean>("replaceExisting") ?: false
        transferExecutor.execute {
            try {
                copyDocument(source, destination, name, isDirectory, replace)
                if (move) deleteSource(source, isDirectory)
                mainHandler.post { result.success(true) }
            } catch (error: Exception) {
                mainHandler.post { reportSafError(result, error) }
            }
        }
    }

    private fun reportSafError(result: MethodChannel.Result, error: Exception) {
        when (error) {
            is SecurityException -> result.error("permission_denied", error.message, null)
            is IOException -> {
                val message = error.message.orEmpty()
                val code = when {
                    message.contains("already exists", true) -> "name_conflict"
                    message.contains("space", true) || message.contains("ENOSPC", true) -> "insufficient_space"
                    else -> "io_error"
                }
                result.error(code, error.message, null)
            }
            else -> result.error("storage_error", error.message, null)
        }
    }

    private fun listSafDirectory(uriString: String): List<Map<String, Any?>> {
        val parent = Uri.parse(uriString)
        val anyPersistedReadGrant = contentResolver.persistedUriPermissions.any { permission ->
            permission.isReadPermission && permission.uri.authority == parent.authority
        }
        if (!anyPersistedReadGrant) {
            throw SecurityException("The SAF storage permission is missing or has been revoked")
        }
        val hasDocumentId = parent.pathSegments.contains("document")
        val documentId = if (hasDocumentId) {
            DocumentsContract.getDocumentId(parent)
        } else if (DocumentsContract.isTreeUri(parent)) {
            DocumentsContract.getTreeDocumentId(parent)
        } else {
            DocumentsContract.getDocumentId(parent)
        }
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            parent,
            documentId
        )
        val result = mutableListOf<Map<String, Any?>>()
        val cursor = try {
            contentResolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED
            ),
            null,
            null,
            null
        )
        } catch (error: SecurityException) {
            throw SecurityException("The SAF storage permission is missing or has been revoked", error)
        }
        cursor?.use { cursor: Cursor ->
            while (cursor.moveToNext()) {
                val documentId = cursor.getString(0)
                val name = cursor.getString(1) ?: ""
                val mime = cursor.getString(2)
                val size = if (cursor.isNull(3)) 0L else cursor.getLong(3)
                val modified = if (cursor.isNull(4)) 0L else cursor.getLong(4)
                val documentUri = DocumentsContract.buildDocumentUriUsingTree(parent, documentId)
                result.add(mapOf(
                    "uri" to documentUri.toString(),
                    "name" to name,
                    "isDirectory" to (mime == DocumentsContract.Document.MIME_TYPE_DIR),
                    "size" to size,
                    "modified" to modified
                ))
            }
        }
        return result
    }

    private fun getSafThumbnail(uriString: String, requestedSize: Int): ByteArray? {
        val uri = Uri.parse(uriString)
        val size = requestedSize.coerceIn(128, 2048)
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            contentResolver.loadThumbnail(uri, Size(size, size), null)
        } else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            val sample = calculateInSampleSize(bounds, size)
            val options = BitmapFactory.Options().apply { inSampleSize = sample }
            contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, options)
            }
        } ?: return null
        return bitmap.toJpegBytes()
    }

    private fun getFileThumbnail(path: String, requestedSize: Int): ByteArray? {
        val file = File(path)
        if (!file.isFile) return null
        val size = requestedSize.coerceIn(128, 2048)
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ThumbnailUtils.createVideoThumbnail(file, Size(size, size), null)
        } else {
            @Suppress("DEPRECATION")
            ThumbnailUtils.createVideoThumbnail(
                path,
                android.provider.MediaStore.Images.Thumbnails.MINI_KIND
            )
        } ?: return null
        return bitmap.toJpegBytes()
    }

    private fun calculateInSampleSize(options: BitmapFactory.Options, size: Int): Int {
        var sample = 1
        val longestSide = maxOf(options.outWidth, options.outHeight)
        while (longestSide / sample > size * 2) sample *= 2
        return sample
    }

    private fun Bitmap.toJpegBytes(): ByteArray {
        return ByteArrayOutputStream().use { output ->
            compress(Bitmap.CompressFormat.JPEG, 85, output)
            output.toByteArray()
        }
    }

    private fun copyDocument(
        source: String,
        destination: String,
        name: String,
        isDirectory: Boolean,
        replaceExisting: Boolean = false,
        visitedDirectories: MutableSet<String> = mutableSetOf()
    ) {
        if (isDirectory) {
            val identity = if (source.startsWith("content://")) source else File(source).canonicalPath
            if (!visitedDirectories.add(identity)) {
                throw IOException("A folder cycle was found during copy")
            }
        }
        val destinationUri = if (destination.startsWith("content://")) Uri.parse(destination) else null
        if (replaceExisting && destinationExists(destination, name)) {
            val temporaryName = ".${name}.transfer-${System.nanoTime()}"
            copyDocument(source, destination, temporaryName, isDirectory)
            replaceStagedDocument(destination, temporaryName, name, isDirectory)
            return
        }
        ensureDestinationAvailable(destination, name)
        if (isDirectory) {
            val created = if (destinationUri != null) {
                DocumentsContract.createDocument(contentResolver, destinationUri, DocumentsContract.Document.MIME_TYPE_DIR, name)
                    ?: throw IOException("Could not create destination folder")
            } else {
                val folder = File(destination, name)
                if (!folder.mkdirs() && !folder.isDirectory) throw IOException("Could not create destination folder")
                null
            }
            val children = if (source.startsWith("content://")) {
                listSafDirectory(source)
            } else {
                File(source).listFiles()?.map { file ->
                    mapOf("uri" to file.absolutePath, "name" to file.name, "isDirectory" to file.isDirectory)
                } ?: throw IOException("Could not list source folder")
            }
            try {
                children.forEach { child ->
                    copyDocument(
                        child["uri"] as String,
                        created?.toString() ?: File(destination, name).absolutePath,
                        child["name"] as String,
                        child["isDirectory"] as Boolean,
                        visitedDirectories = visitedDirectories
                    )
                }
            } catch (error: Exception) {
                if (created != null) {
                    runCatching { DocumentsContract.deleteDocument(contentResolver, created) }
                } else {
                    File(destination, name).deleteRecursively()
                }
                throw error
            }
            return
        }

        if (destinationUri != null) {
            val target = DocumentsContract.createDocument(contentResolver, destinationUri, mimeType(name), name)
                ?: throw IOException("Could not create destination file")
            try {
                val input = (if (source.startsWith("content://")) contentResolver.openInputStream(Uri.parse(source)) else FileInputStream(source))
                    ?: throw IOException("Could not read source file")
                val output = contentResolver.openOutputStream(target, "w") ?: throw IOException("Could not write destination file")
                val copied = input.use { from -> output.use { to -> from.copyTo(to) } }
                val expected = sourceSize(source)
                if (expected != null && copied != expected) {
                    throw IOException("The destination copy is incomplete")
                }
                val destinationSize = querySize(target)
                if (expected != null && destinationSize != null && destinationSize != expected) {
                    throw IOException("The destination copy could not be verified")
                }
            } catch (error: Exception) {
                runCatching { DocumentsContract.deleteDocument(contentResolver, target) }
                throw error
            }
        } else {
            val target = File(destination, name)
            val input = (if (source.startsWith("content://")) contentResolver.openInputStream(Uri.parse(source)) else FileInputStream(source))
                ?: throw IOException("Could not read source file")
            try {
                val copied = input.use { from -> FileOutputStream(target).use { to -> from.copyTo(to) } }
                val expected = sourceSize(source)
                if (expected != null && copied != expected) {
                    throw IOException("The destination copy is incomplete")
                }
                if (!target.isFile || target.length() != copied) {
                    throw IOException("The destination copy could not be verified")
                }
            } catch (error: Exception) {
                target.delete()
                throw error
            }
        }
    }

    private fun registerMediaReceiver() {
        if (mediaReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_MOUNTED)
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_EJECT)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addDataScheme("file")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(mediaReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(mediaReceiver, filter)
        }
        mediaReceiverRegistered = true
    }

    override fun onDestroy() {
        if (mediaReceiverRegistered) {
            unregisterReceiver(mediaReceiver)
            mediaReceiverRegistered = false
        }
        super.onDestroy()
    }

    private fun ensureDestinationAvailable(destination: String, name: String) {
        if (destinationExists(destination, name)) {
            throw IOException("A file or folder named '$name' already exists")
        }
    }

    private fun destinationExists(destination: String, name: String): Boolean {
        return if (destination.startsWith("content://")) {
            listSafDirectory(destination).any { it["name"] == name }
        } else {
            File(destination, name).exists()
        }
    }

    private fun replaceStagedDocument(
        destination: String,
        temporaryName: String,
        targetName: String,
        isDirectory: Boolean
    ) {
        if (destination.startsWith("content://")) {
            val children = listSafDirectory(destination)
            val stagedUri = children.firstOrNull { it["name"] == temporaryName }
                ?.get("uri") as? String ?: throw IOException("Staged copy is missing")
            val staged = Uri.parse(stagedUri)
            val existingUri = children.firstOrNull { it["name"] == targetName }
                ?.get("uri") as? String ?: throw IOException("Replacement target is missing")
            val existing = Uri.parse(existingUri)
            val backupName = ".${targetName}.backup-${System.nanoTime()}"
            val backup = DocumentsContract.renameDocument(contentResolver, existing, backupName)
                ?: throw IOException("Could not preserve the existing destination")
            val installed = DocumentsContract.renameDocument(contentResolver, staged, targetName)
            if (installed == null) {
                runCatching { DocumentsContract.renameDocument(contentResolver, backup, targetName) }
                throw IOException("Could not install the completed replacement")
            }
            if (!DocumentsContract.deleteDocument(contentResolver, backup)) {
                throw IOException("Replacement completed, but the backup could not be removed")
            }
        } else {
            val target = File(destination, targetName)
            val staged = File(destination, temporaryName)
            val backup = File(destination, ".${targetName}.backup-${System.nanoTime()}")
            if (!target.renameTo(backup)) throw IOException("Could not preserve the existing destination")
            if (!staged.renameTo(target)) {
                backup.renameTo(target)
                throw IOException("Could not install the completed replacement")
            }
            val deleted = if (isDirectory) backup.deleteRecursively() else backup.delete()
            if (!deleted) throw IOException("Replacement completed, but the backup could not be removed")
        }
    }

    private fun deleteSource(source: String, isDirectory: Boolean) {
        if (source.startsWith("content://")) {
            if (!DocumentsContract.deleteDocument(contentResolver, Uri.parse(source))) {
                throw IOException("The copy completed but the source could not be deleted")
            }
        } else {
            val file = File(source)
            val deleted = if (isDirectory) file.deleteRecursively() else file.delete()
            if (!deleted || file.exists()) {
                throw IOException("The copy completed but the source could not be deleted")
            }
        }
    }

    private fun sourceSize(source: String): Long? {
        if (!source.startsWith("content://")) return File(source).takeIf { it.isFile }?.length()
        return contentResolver.query(
            Uri.parse(source),
            arrayOf(DocumentsContract.Document.COLUMN_SIZE),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
        }
    }

    private fun querySize(uri: Uri): Long? = contentResolver.query(
        uri,
        arrayOf(DocumentsContract.Document.COLUMN_SIZE),
        null,
        null,
        null
    )?.use { cursor ->
        if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
    }

    private fun mimeType(name: String): String {
        val extension = name.substringAfterLast('.', "").lowercase()
        return when (extension) {
            "vid" -> "application/x-vid"
            else -> android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                ?: "application/octet-stream"
        }
    }

    private fun openSafDocument(uriString: String, share: Boolean) {
        val uri = Uri.parse(uriString)
        val name = queryDisplayName(uri) ?: "file"
        val intent = if (share) Intent(Intent.ACTION_SEND) else Intent(Intent.ACTION_VIEW)
        intent.type = mimeType(name)
        intent.putExtra(Intent.EXTRA_STREAM, uri)
        intent.data = if (share) null else uri
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(Intent.createChooser(intent, if (share) "Share file" else "Open with"))
    }

    private fun shareSafDocuments(uriStrings: List<String>) {
        val uris = uriStrings.map { Uri.parse(it) }
        if (uris.isEmpty()) return
        val clip = android.content.ClipData.newUri(contentResolver, "Files", uris.first())
        uris.drop(1).forEach { clip.addItem(android.content.ClipData.Item(it)) }
        val intent = Intent(Intent.ACTION_SEND_MULTIPLE).apply {
            type = "*/*"
            putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
            clipData = clip
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, "Share files"))
    }

    private fun queryDisplayName(uri: Uri): String? {
        return contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    }

    private fun getStorageVolumes(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            val directory = Environment.getExternalStorageDirectory()
            val mounted = Environment.getExternalStorageState(directory) == Environment.MEDIA_MOUNTED
            val stat = if (mounted) runCatching { StatFs(directory.path) }.getOrNull() else null
            val total = stat?.let { it.blockCountLong * it.blockSizeLong } ?: 0L
            val available = stat?.let { it.availableBlocksLong * it.blockSizeLong } ?: 0L
            val permissionGranted = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
            val volumes = mutableListOf<Map<String, Any?>>(
                mapOf(
                "id" to "internal",
                "name" to "Internal Storage",
                "isPrimary" to true,
                "isRemovable" to false,
                "mounted" to mounted,
                "state" to Environment.getExternalStorageState(directory),
                "path" to if (mounted) directory.absolutePath else null,
                "treeUri" to null,
                "directAccess" to (mounted && isDirectDirectoryAccessible(directory)),
                "fileAccessGranted" to permissionGranted,
                "androidApiLevel" to Build.VERSION.SDK_INT,
                "totalBytes" to total,
                "availableBytes" to available,
                "usedBytes" to (total - available).coerceAtLeast(0L)
            ))
            getExternalFilesDirs(null).drop(1).filterNotNull().forEach { appDirectory ->
                val root = runCatching {
                    var candidate = appDirectory.canonicalFile
                    repeat(4) {
                        candidate = candidate.parentFile ?: throw IOException("Unable to resolve removable volume root")
                    }
                    candidate
                }.getOrNull() ?: return@forEach
                val state = Environment.getExternalStorageState(root)
                val isMounted = state == Environment.MEDIA_MOUNTED
                val volumeStat = if (isMounted) runCatching { StatFs(root.path) }.getOrNull() else null
                val volumeTotal = volumeStat?.let { it.blockCountLong * it.blockSizeLong } ?: 0L
                val volumeAvailable = volumeStat?.let { it.availableBlocksLong * it.blockSizeLong } ?: 0L
                val volumeId = "removable:${root.name}"
                volumes.add(mapOf(
                    "id" to volumeId,
                    "name" to "SD Card",
                    "isPrimary" to false,
                    "isRemovable" to true,
                    "mounted" to isMounted,
                    "state" to state,
                    "path" to if (isMounted) root.absolutePath else null,
                    "treeUri" to null,
                    "directAccess" to (isMounted && isDirectDirectoryAccessible(root)),
                    "fileAccessGranted" to permissionGranted,
                    "androidApiLevel" to Build.VERSION.SDK_INT,
                    "totalBytes" to volumeTotal,
                    "availableBytes" to volumeAvailable,
                    "usedBytes" to (volumeTotal - volumeAvailable).coerceAtLeast(0L)
                ))
            }
            return volumes
        }
        val manager = getSystemService(STORAGE_SERVICE) as StorageManager
        val grants = getSharedPreferences("storage_access", MODE_PRIVATE)
        return manager.storageVolumes.mapNotNull { volume ->
            val isPrimary = volume.isPrimary
            val directory = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) volume.directory else if (isPrimary) Environment.getExternalStorageDirectory() else null
            val state = if (directory != null) Environment.getExternalStorageState(directory) else volume.state
            val mounted = state == Environment.MEDIA_MOUNTED
            val statsPath = directory ?: getExternalFilesDirs(null).firstOrNull { file ->
                runCatching {
                    val candidate = manager.getStorageVolume(file)
                    candidate?.let {
                        it.uuid == volume.uuid &&
                            it.isPrimary == volume.isPrimary &&
                            it.isRemovable == volume.isRemovable
                    } == true
                }.getOrDefault(false)
            }
            val stat = if (mounted && statsPath != null) runCatching { StatFs(statsPath.path) }.getOrNull() else null
            val total = stat?.let { it.blockCountLong * it.blockSizeLong } ?: 0L
            val available = stat?.let { it.availableBlocksLong * it.blockSizeLong } ?: 0L
            val uuid = volume.uuid
            val id = if (isPrimary) "internal" else "removable:${uuid ?: volume.getDescription(this)}"
            val accessUri = if (isPrimary) null else validatedStorageTreeUri(
                grants = grants,
                volumeId = id,
                volumeUuid = uuid
            )
            mapOf(
                "id" to id,
                "name" to if (isPrimary) "Internal Storage" else volume.getDescription(this),
                "isPrimary" to isPrimary,
                "isRemovable" to volume.isRemovable,
                "mounted" to mounted,
                "state" to state,
                "path" to if (mounted) directory?.absolutePath else null,
                "treeUri" to accessUri,
                "directAccess" to (mounted && isDirectDirectoryAccessible(directory)),
                "fileAccessGranted" to when {
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> Environment.isExternalStorageManager()
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
                    else -> true
                },
                "androidApiLevel" to Build.VERSION.SDK_INT,
                "totalBytes" to total,
                "availableBytes" to available,
                "usedBytes" to (total - available).coerceAtLeast(0L)
            )
        }
    }

    private fun requestStorageAccess(volumeId: String, result: MethodChannel.Result) {
        if (accessResult != null) {
            result.error("picker_busy", "A storage access request is already active", null)
            return
        }
        pendingVolumeId = volumeId
        pendingVolumeUuid = volumeId.substringAfter(':', "").takeIf { it.isNotBlank() }
        accessResult = result
        val manager = getSystemService(STORAGE_SERVICE) as StorageManager
        val requestedVolume = manager.storageVolumes.firstOrNull { candidate ->
            !candidate.isPrimary &&
                ("removable:${candidate.uuid ?: candidate.getDescription(this)}" == volumeId)
        }
        val initialRoot = pendingVolumeUuid?.let { uuid ->
            DocumentsContract.buildDocumentUri(
                "com.android.externalstorage.documents",
                "$uuid:"
            )
        }
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && requestedVolume != null) {
            requestedVolume.createOpenDocumentTreeIntent()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        }.apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && initialRoot != null) {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialRoot)
            }
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            startActivityForResult(intent, treePickerRequestCode)
        } catch (error: Exception) {
            accessResult = null
            pendingVolumeId = null
            pendingVolumeUuid = null
            result.error("saf_unavailable", error.message, null)
        }
    }

    @Deprecated("Deprecated in Android, used for the Flutter SAF picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != treePickerRequestCode) return
        val result = accessResult ?: return
        val resultData = data
        val uri = resultData?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
        } else {
            val selectedDocumentId = runCatching {
                DocumentsContract.getTreeDocumentId(uri)
            }.getOrNull()
            val expectedUuid = pendingVolumeUuid
            if (expectedUuid == null || selectedDocumentId?.equals("$expectedUuid:", ignoreCase = true) != true) {
                result.error(
                    "wrong_storage_root",
                    "Select the root of the requested SD card, not an individual folder.",
                    null
                )
                accessResult = null
                pendingVolumeId = null
                pendingVolumeUuid = null
                return
            }
            val flags = (resultData?.flags ?: 0) and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            try {
                contentResolver.takePersistableUriPermission(uri, flags)
            } catch (error: SecurityException) {
                result.error("persist_failed", error.message, null)
                accessResult = null
                pendingVolumeId = null
                pendingVolumeUuid = null
                return
            }
            val savedPermission = contentResolver.persistedUriPermissions.any { permission ->
                permission.uri == uri && permission.isReadPermission && permission.isWritePermission
            }
            if (!savedPermission) {
                result.error("persist_failed", "Android did not persist the SD card permission", null)
                accessResult = null
                pendingVolumeId = null
                pendingVolumeUuid = null
                return
            }
            getSharedPreferences("storage_access", MODE_PRIVATE).edit()
                .putString(pendingVolumeId, uri.toString()).apply()
            result.success(uri.toString())
        }
        accessResult = null
        pendingVolumeId = null
        pendingVolumeUuid = null
        channel.invokeMethod("storageChanged", null)
    }

    private fun isDirectDirectoryAccessible(directory: java.io.File?): Boolean {
        if (directory == null || !directory.exists() || !directory.isDirectory) return false
        if (!directory.canRead()) return false
        return runCatching {
            directory.listFiles() != null
        }.getOrDefault(false)
    }

    private fun validatedStorageTreeUri(
        grants: android.content.SharedPreferences,
        volumeId: String,
        volumeUuid: String?
    ): String? {
        val stored = grants.getString(volumeId, null) ?: return null
        val uri = runCatching { Uri.parse(stored) }.getOrNull() ?: return null
        val rootDocumentId = runCatching {
            DocumentsContract.getTreeDocumentId(uri)
        }.getOrNull()
        val persisted = contentResolver.persistedUriPermissions.any { permission ->
            permission.uri == uri && permission.isReadPermission && permission.isWritePermission
        }
        val isVolumeRoot = volumeUuid != null && rootDocumentId == "$volumeUuid:"
        if (persisted && isVolumeRoot) return stored

        if (persisted) {
            runCatching {
                contentResolver.releasePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            }
        }
        grants.edit().remove(volumeId).apply()
        return null
    }
}
