import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/pessoa.dart';
import '../storage_access_service.dart';
import 'etr.dart';

class EtrExportProgress {
  const EtrExportProgress(this.completed, this.total, this.label);
  final int completed;
  final int total;
  final String label;
  double get fraction => total <= 0 ? 0 : (completed / total).clamp(0.0, 1.0);
}

class EtrExportEstimate {
  const EtrExportEstimate(this.itemCount, this.byteEstimate);
  final int itemCount;
  final int byteEstimate;

  String get label {
    if (byteEstimate < 1024 * 1024) return '$itemCount itens, ${(byteEstimate / 1024).ceil()} KB estimados';
    return '$itemCount itens, ${(byteEstimate / (1024 * 1024)).toStringAsFixed(1)} MB estimados';
  }
}

class EtrExportController {
  bool _canceled = false;
  bool get isCanceled => _canceled;
  void cancel() => _canceled = true;
}

class EtrExportCanceled implements Exception {
  const EtrExportCanceled();
}

class EtrExportService {
  EtrExportService._();
  static final instance = EtrExportService._();

  Future<void> exportAndShare({
    required String mode,
    required String password,
    int? preservationCaseId,
    EtrExportController? controller,
    void Function(EtrExportProgress progress)? onProgress,
  }) async {
    if (password.length < 12) throw const FormatException('A senha precisa ter pelo menos 12 caracteres.');
    final client = PessoaRepository.supabaseClient;
    final operationRaw = await client.rpc('etr_start_export', params: {'p_mode': mode, 'p_case_id': preservationCaseId});
    final operation = Map<String, dynamic>.from(operationRaw as Map);
    final operationId = (operation['id'] as num).toInt();
    final tempDirectory = await Directory.systemTemp.createTemp('aeterna-etr-');
    final salt = Uint8List.fromList(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    final encryptionKey = EtrCrypto.deriveKey(password, salt);
    late final EtrExportEstimate estimate;
    try {
      final estimateRaw = await client.rpc('etr_estimate_export', params: {'p_operation_id': operationId});
      final estimateRow = Map<String, dynamic>.from((estimateRaw as List).single as Map);
      estimate = EtrExportEstimate((estimateRow['item_count'] as num).toInt(), (estimateRow['byte_estimate'] as num).toInt());
      onProgress?.call(EtrExportProgress(0, 1, estimate.label));
      final records = <_TempEntry>[];
      final recordTypes = ['memory', 'person', 'relationship', 'memorial', 'contribution', 'narrative', 'timeline', 'external_reference'];
      for (var index = 0; index < recordTypes.length; index++) {
        _checkCanceled(controller);
        onProgress?.call(EtrExportProgress(index, recordTypes.length + 1, 'Preparando ${recordTypes[index]}'));
        final rows = await client.rpc('etr_export_records', params: {'p_operation_id': operationId, 'p_record_type': recordTypes[index]}) as List;
        if (rows.isEmpty) continue;
        final plain = File('${tempDirectory.path}/records_$index.ndjson');
        final sink = plain.openWrite();
        for (final raw in rows) {
          sink.writeln(jsonEncode(Map<String, dynamic>.from(raw as Map)['payload']));
        }
        await sink.flush();
        await sink.close();
        records.add(await _encryptEntry(plain, tempDirectory, 'records/$index.ndjson', encryptionKey));
      }

      final mediaRows = await client.rpc('etr_export_media', params: {'p_operation_id': operationId}) as List;
      final mediaRecords = <Map<String, dynamic>>[];
      final mediaEntries = <_TempEntry>[];
      for (var index = 0; index < mediaRows.length; index++) {
        _checkCanceled(controller);
        onProgress?.call(EtrExportProgress(index, mediaRows.length + 1, 'Baixando mídia ${index + 1} de ${mediaRows.length}'));
        final row = Map<String, dynamic>.from(mediaRows[index] as Map);
        final plain = await _downloadMedia(row, tempDirectory);
        final originalHash = await _hashFile(plain);
        final entryPath = 'media/${row['portable_id']}.bin';
        mediaRecords.add({'portable_id': row['portable_id'], 'record_type': 'media', 'ownership_scope': 'owned', 'data': {'object_ref': row['portable_id'], 'original_sha256': originalHash.sha256, 'size': originalHash.size, 'source_portable_ids': row['source_portable_ids'] ?? const []}});
        mediaEntries.add(await _encryptEntry(plain, tempDirectory, entryPath, encryptionKey));
      }
      if (mediaRecords.isNotEmpty) {
        final mediaRecordFile = File('${tempDirectory.path}/media.ndjson');
        final sink = mediaRecordFile.openWrite();
        for (final record in mediaRecords) {
          sink.writeln(jsonEncode(record));
        }
        await sink.flush();
        await sink.close();
        records.add(await _encryptEntry(mediaRecordFile, tempDirectory, 'records/media.ndjson', encryptionKey));
      }

      final manifestEntries = [...records, ...mediaEntries].map((entry) => entry.descriptor).toList();
      final manifest = EtrManifest(
        archiveId: 'export-$operationId',
        createdAt: DateTime.now().toUtc(),
        producer: 'aeterna-mobile',
        encryption: {'mode': 'aes-256-gcm', 'algorithm': 'AES-256-GCM', 'key_derivation': 'pbkdf2-sha256', 'salt_base64': base64Encode(salt), 'iterations': 210000},
        entries: manifestEntries,
      );
      final output = File('${tempDirectory.path}/aeterna-$operationId.etr');
      await const EtrArchiveWriter().write(file: output, manifest: manifest, entries: [...records, ...mediaEntries].map((entry) => EtrEntrySource(path: entry.descriptor.path, data: entry.file.openRead())).toList());
      await client.rpc('etr_finish_export', params: {'p_operation_id': operationId, 'p_status': 'completed', 'p_item_count': estimate.itemCount, 'p_byte_estimate': await output.length()});
      onProgress?.call(EtrExportProgress(1, 1, 'Arquivo pronto'));
      await Share.shareXFiles([XFile(output.path)], text: 'Exportação aEterna Transfer Record');
    } on EtrExportCanceled {
      await _finishQuietly(client, operationId, 'canceled', 'canceled');
      rethrow;
    } catch (error) {
      await _finishQuietly(client, operationId, 'failed', error is FormatException ? 'invalid_export' : 'export_failed');
      rethrow;
    } finally {
      await tempDirectory.delete(recursive: true);
    }
  }

  Future<_TempEntry> _encryptEntry(File plain, Directory directory, String path, Uint8List key) async {
    final nonce = Uint8List.fromList(List<int>.generate(12, (_) => Random.secure().nextInt(256)));
    final encrypted = File('${directory.path}/encrypted_${Random.secure().nextInt(1 << 30)}.bin');
    await EtrCrypto.encryptFile(input: plain, output: encrypted, key: key, nonce: nonce);
    final digest = await _hashFile(encrypted);
    return _TempEntry(encrypted, EtrEntryDescriptor(path: path, kind: path.startsWith('media/') ? 'media' : 'records', sha256: digest.sha256, size: digest.size, ownerScope: 'owned'));
  }

  Future<File> _downloadMedia(Map<String, dynamic> row, Directory directory) async {
    final url = await StorageAccessService(PessoaRepository.supabaseClient).signedUrl(row['bucket_id'] as String, row['object_path'] as String, expiresIn: 3600);
    final request = await HttpClient().getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) throw const HttpException('media_download_failed');
    final file = File('${directory.path}/media_${Random.secure().nextInt(1 << 30)}.bin');
    final sink = file.openWrite();
    await response.pipe(sink);
    return file;
  }

  Future<_HashResult> _hashFile(File file) async {
    final sink = _DigestSink();
    final converter = sha256.startChunkedConversion(sink);
    var size = 0;
    await for (final chunk in file.openRead()) {
      size += chunk.length;
      converter.add(chunk);
    }
    converter.close();
    return _HashResult(size, sink.value.toString());
  }

  void _checkCanceled(EtrExportController? controller) {
    if (controller?.isCanceled == true) throw const EtrExportCanceled();
  }

  Future<void> _finishQuietly(dynamic client, int operationId, String status, String code) async {
    try { await client.rpc('etr_finish_export', params: {'p_operation_id': operationId, 'p_status': status, 'p_error_code': code}); } catch (_) {}
  }
}

class _TempEntry {
  const _TempEntry(this.file, this.descriptor);
  final File file;
  final EtrEntryDescriptor descriptor;
}

class _HashResult {
  const _HashResult(this.size, this.sha256);
  final int size;
  final String sha256;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest event) => value = event;
  @override
  void close() {}
}
