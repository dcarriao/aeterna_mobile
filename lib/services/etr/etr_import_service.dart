import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:supabase/supabase.dart';

import '../../models/pessoa.dart';
import 'etr.dart';

class EtrImportProgress {
  const EtrImportProgress(this.completed, this.total, this.label);
  final int completed;
  final int total;
  final String label;
  double get fraction => total <= 0 ? 0 : (completed / total).clamp(0.0, 1.0);
}

class EtrImportController {
  bool _canceled = false;
  bool get isCanceled => _canceled;
  void cancel() => _canceled = true;
}

class EtrImportPreviewItem {
  const EtrImportPreviewItem({required this.portableId, required this.recordType, required this.title, required this.size});
  final String portableId;
  final String recordType;
  final String title;
  final int size;
}

class EtrImportPreview {
  const EtrImportPreview({required this.file, required this.archiveId, required this.manifestSha256, required this.items, required this.media, required this.requiredBytes});
  final File file;
  final String archiveId;
  final String manifestSha256;
  final List<EtrImportPreviewItem> items;
  final List<EtrImportPreviewItem> media;
  final int requiredBytes;
}

class EtrImportService {
  EtrImportService._();
  static final instance = EtrImportService._();

  Future<EtrImportPreview> inspect(XFile selectedFile, String password, {void Function(EtrImportProgress progress)? onProgress}) async {
    if (!selectedFile.name.toLowerCase().endsWith('.etr')) throw const FormatException('Selecione um arquivo .etr.');
    if (password.isEmpty) throw const FormatException('Informe a senha do arquivo.');
    final file = File(selectedFile.path);
    final reader = await EtrZipReader.open(file);
    final manifestBytes = await reader.readEntry('etr/manifest.json');
    final manifest = EtrManifest.fromJson(jsonDecode(utf8.decode(manifestBytes)) as Map<String, dynamic>);
    final encryption = manifest.encryption;
    if (encryption['mode'] != 'aes-256-gcm' || encryption['algorithm'] != 'AES-256-GCM') throw const FormatException('Formato de criptografia não suportado.');
    final saltValue = encryption['salt_base64'];
    final iterations = encryption['iterations'];
    if (saltValue is! String || iterations is! num) throw const FormatException('Parâmetros de recuperação inválidos.');
    final key = EtrCrypto.deriveKey(password, Uint8List.fromList(base64Decode(saltValue)), iterations: iterations.toInt());
    final temp = await Directory.systemTemp.createTemp('aeterna-etr-inspect-');
    try {
      final items = <EtrImportPreviewItem>[];
      final mediaById = <String, EtrImportPreviewItem>{};
      var processed = 0;
      final dataEntries = manifest.entries.where((entry) => entry.path.startsWith('records/')).toList();
      for (final descriptor in dataEntries) {
        _checkCanceled(null);
        if (await reader.entrySha256(descriptor.path) != descriptor.sha256) throw const FormatException('Integridade do arquivo rejeitada.');
        final plain = File('${temp.path}/entry_$processed.ndjson');
        await EtrCrypto.decryptStreamToFile(input: reader.openEntryStream(descriptor.path), output: plain, key: key);
        await for (final line in plain.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
          if (line.trim().isEmpty) continue;
          final record = jsonDecode(line) as Map<String, dynamic>;
          final data = (record['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
          final type = record['record_type'] as String? ?? 'unknown';
          final id = record['portable_id'] as String? ?? '';
          final title = (data['title'] ?? data['name'] ?? data['content'] ?? type).toString();
          final item = EtrImportPreviewItem(portableId: id, recordType: type, title: title, size: line.length);
          if (type == 'media') {
            mediaById[id] = item;
          } else {
            items.add(item);
          }
        }
        processed++;
        onProgress?.call(EtrImportProgress(processed, dataEntries.length, 'Validando registros'));
      }
      for (final descriptor in manifest.entries.where((entry) => entry.path.startsWith('media/'))) {
        if (await reader.entrySha256(descriptor.path) != descriptor.sha256) throw const FormatException('Integridade da mídia rejeitada.');
        final id = descriptor.path.split('/').last.split('.').first;
        mediaById[id] ??= EtrImportPreviewItem(portableId: id, recordType: 'media', title: descriptor.path, size: descriptor.size);
      }
      final media = mediaById.values.toList();
      return EtrImportPreview(file: file, archiveId: manifest.archiveId, manifestSha256: sha256.convert(manifestBytes).toString(), items: items, media: media, requiredBytes: media.fold(0, (sum, item) => sum + item.size));
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<void> importPreview({required EtrImportPreview preview, required String password, required String mode, Set<String>? selectedPortableIds, EtrImportController? controller, void Function(EtrImportProgress progress)? onProgress}) async {
    if (password.isEmpty) throw const FormatException('Informe a senha do arquivo.');
    final client = PessoaRepository.supabaseClient;
    final operationRaw = await client.rpc('etr_start_import', params: {'p_idempotency_key': '${preview.archiveId}:${preview.manifestSha256}', 'p_archive_id': preview.archiveId, 'p_manifest_sha256': preview.manifestSha256, 'p_target_mode': mode});
    final operation = Map<String, dynamic>.from(operationRaw as Map);
    final operationId = (operation['id'] as num).toInt();
    final temp = await Directory.systemTemp.createTemp('aeterna-etr-import-');
    try {
      final reader = await EtrZipReader.open(preview.file);
      final manifest = EtrManifest.fromJson(jsonDecode(utf8.decode(await reader.readEntry('etr/manifest.json'))) as Map<String, dynamic>);
      final encryption = manifest.encryption;
      final key = EtrCrypto.deriveKey(password, Uint8List.fromList(base64Decode(encryption['salt_base64'] as String)), iterations: (encryption['iterations'] as num).toInt());
      final allowed = selectedPortableIds;
      var count = 0;
      final recordEntries = manifest.entries.where((entry) => entry.path.startsWith('records/'));
      for (final descriptor in recordEntries) {
        _checkCanceled(controller);
        if (await reader.entrySha256(descriptor.path) != descriptor.sha256) throw const FormatException('Integridade do arquivo rejeitada.');
        final plain = File('${temp.path}/records_$count.ndjson');
        await EtrCrypto.decryptStreamToFile(input: reader.openEntryStream(descriptor.path), output: plain, key: key);
        await for (final line in plain.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
          if (line.trim().isEmpty) continue;
          final record = jsonDecode(line) as Map<String, dynamic>;
          final portableId = record['portable_id'] as String;
          final selected = allowed == null || allowed.contains(portableId);
          if (record['record_type'] == 'media') {
            final data = (record['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
            await client.rpc('etr_import_stage_media', params: {'p_operation_id': operationId, 'p_portable_id': portableId, 'p_sha256': data['original_sha256'], 'p_byte_size': data['size'], 'p_selected': selected, 'p_source_portable_ids': (data['source_portable_ids'] as List?)?.cast<String>() ?? const <String>[]});
          } else {
            await client.rpc('etr_import_stage_item', params: {'p_operation_id': operationId, 'p_portable_id': portableId, 'p_record_type': record['record_type'], 'p_ownership_scope': record['ownership_scope'], 'p_payload': record, 'p_selected': selected, 'p_minor_authorized': false});
          }
          count++;
        }
        onProgress?.call(EtrImportProgress(count, max(1, preview.items.length), 'Preparando importação'));
      }
      await client.rpc('etr_validate_import_references', params: {'p_operation_id': operationId});
      final preparation = await client.rpc('etr_prepare_import', params: {'p_operation_id': operationId});
      final planRows = await client.rpc('etr_import_media_plan', params: {'p_operation_id': operationId}) as List;
      final plan = planRows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
      final mediaDescriptors = {for (final entry in manifest.entries.where((entry) => entry.path.startsWith('media/'))) entry.path.split('/').last.split('.').first: entry};
      for (var index = 0; index < plan.length; index++) {
        _checkCanceled(controller);
        final media = plan[index];
        final descriptor = mediaDescriptors[media['portable_id']];
        if (descriptor == null) throw const FormatException('Referência de mídia ausente.');
        final output = File('${temp.path}/${media['portable_id']}.bin');
        await EtrCrypto.decryptStreamToFile(input: reader.openEntryStream(descriptor.path), output: output, key: key);
        final bucket = media['bucket_id'] as String;
        await client.storage.from(bucket).upload(media['object_path'] as String, output, fileOptions: FileOptions(contentType: media['content_type'] as String? ?? 'application/octet-stream', upsert: false));
        onProgress?.call(EtrImportProgress(index + 1, max(1, plan.length), 'Enviando mídia ${index + 1} de ${plan.length}'));
      }
      await client.rpc('etr_commit_import', params: {'p_operation_id': operationId});
      await client.rpc('etr_finalize_import_links', params: {'p_operation_id': operationId});
      onProgress?.call(const EtrImportProgress(1, 1, 'Importação concluída'));
      // Keep the response consumed so the contract remains visible to future site clients.
      if (preparation is List && preparation.isEmpty) throw const FormatException('Preparação sem resultado.');
    } on EtrImportCanceled {
      await _recoverOrCancelQuietly(client, operationId, 'canceled');
      rethrow;
    } catch (error) {
      await _recoverOrCancelQuietly(client, operationId, error is FormatException ? 'invalid_import' : 'import_failed');
      rethrow;
    } finally {
      await temp.delete(recursive: true);
    }
  }

  void _checkCanceled(EtrImportController? controller) {
    if (controller?.isCanceled == true) throw const EtrImportCanceled();
  }

  Future<void> _cancelQuietly(dynamic client, int operationId, String code) async {
    try { await client.rpc('etr_cancel_import', params: {'p_operation_id': operationId, 'p_error_code': code}); } catch (_) {}
  }

  Future<void> _recoverOrCancelQuietly(dynamic client, int operationId, String code) async {
    try {
      await client.rpc('etr_mark_import_needs_compensation', params: {'p_operation_id': operationId, 'p_error_code': code});
      await client.rpc('etr_recover_import', params: {'p_operation_id': operationId, 'p_error_code': code});
    } catch (_) {
      await _cancelQuietly(client, operationId, code);
      return;
    }
    try {
      final plan = await client.rpc('etr_import_recovery_plan', params: {'p_operation_id': operationId}) as List;
      for (final raw in plan) {
        final item = Map<String, dynamic>.from(raw as Map);
        await client.storage.from(item['bucket_id'] as String).remove([item['object_path'] as String]);
      }
      await client.rpc('etr_confirm_import_recovery', params: {'p_operation_id': operationId});
    } catch (_) {}
  }
}

class EtrImportCanceled implements Exception {
  const EtrImportCanceled();
}
