import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:permission_handler/permission_handler.dart';
import '../data/database_helper.dart';

class FileService {
  /// الحصول على مسار المجلد التقني المعزول تماماً عن نظام التشغيل والمعرض
  static Future<String> get _privateMediaFolder async {
    // نستخدم getApplicationSupportDirectory لأنه المجلد الأكثر أماناً وعزلاً في أندرويد
    final directory = await getApplicationSupportDirectory();
    final path = p.join(directory.path, '.system_vault_data');
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    
    // ملف .nomedia لضمان عدم قيام أي تطبيق بمسح المجلد
    final noMedia = File(p.join(path, '.nomedia'));
    if (!await noMedia.exists()) {
      await noMedia.create();
    }
    return path;
  }

  /// معالجة وحفظ الملف بنظام الضغط المتوازن (جودة ممتازة + حجم صغير)
  static Future<bool> processAndSaveMedia(File sourceFile, String type) async {
    try {
      final folderPath = await _privateMediaFolder;
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      
      // نستخدم امتداد غير معروف للنظام لمنع المعرض من التعرف عليه كصورة أو فيديو
      final internalFileName = 'vlt_${timestamp}_${(timestamp % 1000).toString()}.dat';
      final targetPath = p.join(folderPath, internalFileName);

      Uint8List? thumbnailData;
      
      if (type == 'image') {
        // ضغط متوازن: الحفاظ على الدقة مع تقليل الحجم بشكل كبير
        // الهدف: صورة واضحة جداً بحجم ~40-60KB
        final compressedImage = await FlutterImageCompress.compressAndGetFile(
          sourceFile.path,
          targetPath,
          quality: 60, // جودة ممتازة للعرض
          minWidth: 1280, // دقة عالية (HD)
          minHeight: 1280,
          format: CompressFormat.webp,
        );

        if (compressedImage == null) {
          await sourceFile.copy(targetPath);
        }

        // صورة مصغرة فائقة الخفة لقاعدة البيانات للتصفح السريع
        thumbnailData = await FlutterImageCompress.compressWithList(
          await sourceFile.readAsBytes(),
          minHeight: 100,
          minWidth: 100,
          quality: 30,
          format: CompressFormat.webp,
        );
      } else {
        // للفيديوهات: يتم نسخها للمجلد المعزول حالياً
        // سيتم تخزينها بامتداد .dat لإخفائها عن المعرض
        await sourceFile.copy(targetPath);
      }

      await DatabaseHelper.instance.insertMedia({
        'file_name': p.basename(sourceFile.path),
        'internal_path': internalFileName,
        'thumbnail_data': thumbnailData,
        'type': type,
        'created_at': DateTime.now().toIso8601String(),
        'original_path': sourceFile.path,
      });

      return true;
    } catch (e) {
      debugPrint('Error processing media: $e');
      return false;
    }
  }

  /// الحصول على الملف من المجلد المعزول
  static Future<File?> getMediaFile(String internalFileName) async {
    try {
      final folderPath = await _privateMediaFolder;
      final file = File(p.join(folderPath, internalFileName));
      if (await file.exists()) {
        return file;
      }
      return null;
    } catch (e) {
      debugPrint('Error getting media file: $e');
      return null;
    }
  }

  /// تنزيل الملف تلقائياً إلى مجلد Downloads العام
  static Future<String?> downloadToPublicFolder(String internalFileName, String originalName) async {
    try {
      // طلب صلاحيات التخزين للأندرويد
      if (Platform.isAndroid) {
        if (!await Permission.storage.request().isGranted && 
            !await Permission.manageExternalStorage.request().isGranted) {
          return 'permission_denied';
        }
      }

      final sourceFile = await getMediaFile(internalFileName);
      if (sourceFile == null) return 'file_not_found';

      Directory? downloadsDir;
      if (Platform.isAndroid) {
        downloadsDir = Directory('/storage/emulated/0/Download');
      } else {
        downloadsDir = await getDownloadsDirectory();
      }

      if (downloadsDir == null || !await downloadsDir.exists()) {
        downloadsDir = await getExternalStorageDirectory();
      }

      if (downloadsDir != null) {
        final targetPath = p.join(downloadsDir.path, originalName);
        await sourceFile.copy(targetPath);
        return targetPath;
      }
      return 'path_not_found';
    } catch (e) {
      debugPrint('Error downloading: $e');
      return 'error';
    }
  }

  /// حذف الملف
  static Future<void> deleteMedia(int id, String internalFileName) async {
    try {
      final folderPath = await _privateMediaFolder;
      final file = File(p.join(folderPath, internalFileName));
      if (await file.exists()) {
        await file.delete();
      }
      await DatabaseHelper.instance.deleteMedia(id);
    } catch (e) {
      debugPrint('Error deleting media: $e');
    }
  }
}
