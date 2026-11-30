import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class StaffProcessedEvidence {
  final String photoUuid;
  final String filePath;
  final String sha256Hex;
  final int sizeBytes;
  final String idempotencyKey;

  const StaffProcessedEvidence({
    required this.photoUuid,
    required this.filePath,
    required this.sha256Hex,
    required this.sizeBytes,
    required this.idempotencyKey,
  });

  Future<String> readAsBase64() async {
    final bytes = await File(filePath).readAsBytes();
    return base64Encode(bytes);
  }
}

/// Compresses Staff evidence photos (camera/gallery), computes SHA-256 digest,
/// and stores locally under AppDocuments/staff_evidence so offline sync retries
/// never lose the image or duplicate uploads.
class StaffEvidencePhotoService {
  static const int maxTargetBytes = 320 * 1024;

  static Future<Directory> _evidenceDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'staff_evidence'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<StaffProcessedEvidence?> compressAndSaveFile({
    required String sourcePath,
    String prefix = 'staff_ev',
    int maxDimension = 1080,
    String? customDirectoryPath,
  }) async {
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return compressAndSaveBytes(
      rawBytes: bytes,
      prefix: prefix,
      maxDimension: maxDimension,
      customDirectoryPath: customDirectoryPath,
    );
  }

  static Future<StaffProcessedEvidence?> compressAndSaveBytes({
    required Uint8List rawBytes,
    String prefix = 'staff_ev',
    int maxDimension = 1080,
    String? customDirectoryPath,
  }) async {
    var decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;
    decoded = img.bakeOrientation(decoded);

    if (decoded.width > maxDimension || decoded.height > maxDimension) {
      if (decoded.width >= decoded.height) {
        decoded = img.copyResize(decoded, width: maxDimension);
      } else {
        decoded = img.copyResize(decoded, height: maxDimension);
      }
    }

    Uint8List encoded = Uint8List.fromList(img.encodeJpg(decoded, quality: 80));
    for (final q in const [66, 52, 40]) {
      if (encoded.length <= maxTargetBytes) break;
      encoded = Uint8List.fromList(img.encodeJpg(decoded, quality: q));
    }
    if (encoded.length > maxTargetBytes && decoded.width > 720) {
      final smaller = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: 720)
          : img.copyResize(decoded, height: 720);
      encoded = Uint8List.fromList(img.encodeJpg(smaller, quality: 52));
    }

    final dir = customDirectoryPath != null
        ? Directory(customDirectoryPath)
        : await _evidenceDir();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final uuid = const Uuid().v4();
    final safePrefix = prefix.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final targetPath = p.join(dir.path, '${safePrefix}_$uuid.jpg');
    await File(targetPath).writeAsBytes(encoded, flush: true);

    final digest = sha256.convert(encoded).toString();
    return StaffProcessedEvidence(
      photoUuid: uuid,
      filePath: targetPath,
      sha256Hex: digest,
      sizeBytes: encoded.length,
      idempotencyKey: 'PHOTO-$uuid',
    );
  }

  static Future<bool> verifyFileHash(String filePath, String expectedSha256) async {
    if (filePath.isEmpty || expectedSha256.isEmpty) return false;
    final f = File(filePath);
    if (!await f.exists()) return false;
    final bytes = await f.readAsBytes();
    return sha256.convert(bytes).toString().toLowerCase() ==
        expectedSha256.trim().toLowerCase();
  }
}
