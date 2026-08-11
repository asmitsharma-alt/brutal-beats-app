import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../models/backup_archive.dart';
import '../models/backup_payload.dart';

abstract interface class BackupFileGateway {
  Future<String?> saveBackup({
    required String suggestedName,
    required Uint8List bytes,
  });

  Future<Uint8List?> pickBackup({required int maxBytes});
}

class BackupRestoreException implements Exception {
  const BackupRestoreException({
    required this.restoreError,
    required this.rollbackError,
  });

  final Object restoreError;
  final Object rollbackError;

  @override
  String toString() {
    return 'Restore failed and the previous backup state could not be fully '
        'recovered. Restore error: $restoreError. Rollback error: '
        '$rollbackError.';
  }
}

class FilePickerBackupGateway implements BackupFileGateway {
  const FilePickerBackupGateway();

  @override
  Future<String?> saveBackup({
    required String suggestedName,
    required Uint8List bytes,
  }) {
    return FilePicker.saveFile(
      dialogTitle: 'Back up Brutal Beats',
      fileName: suggestedName,
      type: FileType.custom,
      allowedExtensions: const <String>['bbbackup', 'json'],
      bytes: bytes,
    );
  }

  @override
  Future<Uint8List?> pickBackup({required int maxBytes}) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: 'Restore Brutal Beats backup',
      type: FileType.custom,
      allowedExtensions: const <String>['bbbackup', 'json'],
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return null;

    final picked = result.files.single;
    if (picked.size > maxBytes) {
      throw const FormatException('Backup file is too large.');
    }
    final inMemory = picked.bytes;
    if (inMemory != null) return inMemory;

    final path = picked.path;
    if (path == null || path.isEmpty) {
      throw const FormatException('The selected backup could not be read.');
    }
    final file = File(path);
    final handle = await file.open();
    try {
      final boundedBytes = await handle.read(maxBytes + 1);
      if (boundedBytes.length > maxBytes) {
        throw const FormatException('Backup file is too large.');
      }
      return Uint8List.fromList(boundedBytes);
    } finally {
      await handle.close();
    }
  }
}

class BackupService {
  BackupService({BackupFileGateway? gateway})
    : _gateway = gateway ?? const FilePickerBackupGateway();

  // Song identity snapshots and listening history can legitimately exceed
  // 4 MiB for large local libraries. Keep a firm memory-safety ceiling while
  // allowing roughly 20,000 typical song/stat records to round-trip.
  static const maxBackupBytes = 16 * 1024 * 1024;

  final BackupFileGateway _gateway;

  Future<String?> exportArchive(BackupArchive archive) async {
    final bytes = await encodeArchive(archive);
    return _gateway.saveBackup(
      suggestedName: _suggestedName(archive.createdAt),
      bytes: bytes,
    );
  }

  Future<String?> exportPayload(
    AppBackupPayload payload, {
    DateTime? createdAt,
  }) async {
    final timestamp = (createdAt ?? DateTime.now()).toUtc();
    final bytes = await Isolate.run(() {
      // Round-trip validation also protects callers that constructed a typed
      // payload directly instead of using AppBackupPayload.fromJson.
      final validated = AppBackupPayload.fromJson(payload.toJson());
      return _encodeArchive(
        BackupArchive.create(data: validated.toJson(), createdAt: timestamp),
      );
    });
    _validateByteLength(bytes);
    return _gateway.saveBackup(
      suggestedName: _suggestedName(timestamp),
      bytes: bytes,
    );
  }

  Future<BackupArchive?> importArchive() async {
    final bytes = await _gateway.pickBackup(maxBytes: maxBackupBytes);
    if (bytes == null) return null;
    return decodeArchive(bytes);
  }

  Future<AppBackupPayload?> importPayload() async {
    final bytes = await _gateway.pickBackup(maxBytes: maxBackupBytes);
    if (bytes == null) return null;
    _validateByteLength(bytes);
    return Isolate.run(() {
      final archive = _decodeArchive(bytes);
      return AppBackupPayload.fromJson(archive.data);
    });
  }

  Future<Uint8List> encodeArchive(BackupArchive archive) async {
    final payload = await Isolate.run(() => _encodeArchive(archive));
    _validateByteLength(payload);
    return payload;
  }

  Future<BackupArchive> decodeArchive(Uint8List bytes) async {
    _validateByteLength(bytes);
    return Isolate.run(() => _decodeArchive(bytes));
  }

  static Uint8List _encodeArchive(BackupArchive archive) =>
      Uint8List.fromList(utf8.encode(jsonEncode(archive.toJson())));

  static BackupArchive _decodeArchive(Uint8List bytes) {
    _validateJsonStructure(bytes);
    final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
    if (decoded is! Map<Object?, Object?>) {
      throw const FormatException('Backup root must be a JSON object.');
    }
    return BackupArchive.fromJson(Map<String, dynamic>.from(decoded));
  }

  static void _validateJsonStructure(Uint8List bytes) {
    const quote = 0x22;
    const backslash = 0x5c;
    const openBrace = 0x7b;
    const closeBrace = 0x7d;
    const openBracket = 0x5b;
    const closeBracket = 0x5d;
    const maxDocumentDepth = BackupArchive.maxJsonDepth + 2;
    const maxEncodedStringBytes = BackupArchive.maxStringLength * 6 + 2;

    var depth = 0;
    var inString = false;
    var escaped = false;
    var encodedStringBytes = 0;
    for (final byte in bytes) {
      if (inString) {
        encodedStringBytes++;
        if (encodedStringBytes > maxEncodedStringBytes) {
          throw const FormatException('Backup contains an oversized string.');
        }
        if (escaped) {
          escaped = false;
        } else if (byte == backslash) {
          escaped = true;
        } else if (byte == quote) {
          inString = false;
        }
        continue;
      }

      if (byte == quote) {
        inString = true;
        encodedStringBytes = 0;
      } else if (byte == openBrace || byte == openBracket) {
        depth++;
        if (depth > maxDocumentDepth) {
          throw const FormatException('Backup JSON is nested too deeply.');
        }
      } else if (byte == closeBrace || byte == closeBracket) {
        depth--;
        if (depth < 0) {
          throw const FormatException('Backup JSON structure is invalid.');
        }
      }
    }
    if (inString || escaped || depth != 0) {
      throw const FormatException('Backup JSON structure is invalid.');
    }
  }

  static void _validateByteLength(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const FormatException('Backup file is empty.');
    }
    if (bytes.length > maxBackupBytes) {
      throw const FormatException('Backup file is too large.');
    }
  }

  String _suggestedName(DateTime createdAt) {
    final stamp = createdAt.toUtc().toIso8601String().replaceAll(':', '-');
    return 'brutal-beats-$stamp.bbbackup';
  }
}
