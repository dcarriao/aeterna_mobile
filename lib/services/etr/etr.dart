import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' hide Digest;

class EtrLimits {
  const EtrLimits({
    this.maxEntries = 10000,
    this.maxEntryBytes = 2 * 1024 * 1024 * 1024,
    this.maxTotalBytes = 20 * 1024 * 1024 * 1024,
    this.maxCompressionRatio = 1000,
  });

  final int maxEntries;
  final int maxEntryBytes;
  final int maxTotalBytes;
  final int maxCompressionRatio;
}

class EtrFormatException implements Exception {
  const EtrFormatException(this.message);
  final String message;
  @override
  String toString() => 'EtrFormatException: $message';
}

class EtrManifest {
  const EtrManifest({
    required this.archiveId,
    required this.createdAt,
    required this.producer,
    required this.entries,
    this.encryption = const {'mode': 'none'},
    this.schemaVersion = '1.0',
  });

  factory EtrManifest.fromJson(Map<String, dynamic> json) {
    if (json['magic'] != 'aeterna-etr') {
      throw const EtrFormatException('manifest_magic_invalid');
    }
    final version = json['format_version'];
    if (version is! String || !version.startsWith('1.')) {
      throw const EtrFormatException('manifest_version_unsupported');
    }
    final rawEntries = json['entries'];
    if (rawEntries is! List) throw const EtrFormatException('manifest_entries_missing');
    final entries = rawEntries.map((item) {
      if (item is! Map) throw const EtrFormatException('manifest_entry_invalid');
      return EtrEntryDescriptor.fromJson(Map<String, dynamic>.from(item));
    }).toList();
    final paths = <String>{};
    for (final entry in entries) {
      if (!paths.add(entry.path)) throw const EtrFormatException('manifest_duplicate_path');
      EtrZipSafety.validatePath(entry.path);
      if (entry.path == 'etr/manifest.json') throw const EtrFormatException('manifest_self_entry_forbidden');
    }
    return EtrManifest(
      archiveId: json['archive_id'] as String? ?? '',
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      producer: json['producer'] as String? ?? '',
      entries: entries,
      encryption: Map<String, dynamic>.from((json['encryption'] as Map?) ?? const {'mode': 'none'}),
      schemaVersion: version,
    );
  }

  final String archiveId;
  final DateTime createdAt;
  final String producer;
  final List<EtrEntryDescriptor> entries;
  final Map<String, dynamic> encryption;
  final String schemaVersion;

  Map<String, dynamic> toJson() => {
        'magic': 'aeterna-etr',
        'format_version': '1.0',
        'schema_version': schemaVersion,
        'archive_id': archiveId,
        'created_at': createdAt.toUtc().toIso8601String(),
        'producer': producer,
        'encryption': encryption,
        'entries': entries.map((entry) => entry.toJson()).toList(),
      };
}

class EtrEntryDescriptor {
  const EtrEntryDescriptor({
    required this.path,
    required this.kind,
    required this.sha256,
    required this.size,
    this.contentType,
    this.ownerScope = 'owned',
    this.deduplicationId,
  });

  factory EtrEntryDescriptor.fromJson(Map<String, dynamic> json) {
    final path = json['path'] as String?;
    final hash = json['sha256'] as String?;
    final size = json['size'];
    if (path == null || hash == null || size is! num || size < 0) {
      throw const EtrFormatException('manifest_entry_fields_invalid');
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const EtrFormatException('manifest_hash_invalid');
    }
    return EtrEntryDescriptor(
      path: path,
      kind: json['kind'] as String? ?? 'data',
      sha256: hash,
      size: size.toInt(),
      contentType: json['content_type'] as String?,
      ownerScope: json['owner_scope'] as String? ?? 'owned',
      deduplicationId: json['deduplication_id'] as String?,
    );
  }

  final String path;
  final String kind;
  final String sha256;
  final int size;
  final String? contentType;
  final String ownerScope;
  final String? deduplicationId;

  Map<String, dynamic> toJson() => {
        'path': path,
        'kind': kind,
        'sha256': sha256,
        'size': size,
        if (contentType != null) 'content_type': contentType,
        'owner_scope': ownerScope,
        if (deduplicationId != null) 'deduplication_id': deduplicationId,
      };
}

class EtrZipSafety {
  static void validatePath(String path) {
    if (path.isEmpty || path.startsWith('/') || path.contains('\\') || path.contains(':')) {
      throw const EtrFormatException('zip_path_invalid');
    }
    final parts = path.split('/');
    if (parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const EtrFormatException('zip_path_traversal');
    }
  }

  static void validateLimits({required int entries, required int totalBytes, required EtrLimits limits}) {
    if (entries > limits.maxEntries) throw const EtrFormatException('zip_entry_limit_exceeded');
    if (totalBytes > limits.maxTotalBytes) throw const EtrFormatException('zip_total_limit_exceeded');
  }
}

class EtrEntrySource {
  const EtrEntrySource({required this.path, required this.data});
  final String path;
  final Stream<List<int>> data;
}

class EtrArchiveWriter {
  const EtrArchiveWriter({this.limits = const EtrLimits()});
  final EtrLimits limits;

  Future<void> write({required File file, required EtrManifest manifest, required List<EtrEntrySource> entries}) async {
    if (manifest.entries.length != entries.length) throw const EtrFormatException('manifest_entry_count_mismatch');
    final declared = {for (final entry in manifest.entries) entry.path: entry};
    final seen = <String>{};
    final sink = file.openWrite();
    final counter = _CountingSink(sink);
    final central = <_CentralEntry>[];
    var total = 0;

    Future<void> addEntry(String path, Stream<List<int>> data, {EtrEntryDescriptor? descriptor}) async {
      EtrZipSafety.validatePath(path);
      if (descriptor != null && !seen.add(path)) throw const EtrFormatException('manifest_entry_missing');
      final localOffset = counter.count;
      final name = utf8.encode(path);
      counter.add(_localHeader(name.length));
      counter.add(name);
      final crc = _Crc32();
      final digestSink = _DigestSink();
      final hashSink = crypto.sha256.startChunkedConversion(digestSink);
      var size = 0;
      final compressor = ZLibCodec(raw: true).encoder.startChunkedConversion(counter);
      await for (final chunk in data) {
        size += chunk.length;
        if (size > limits.maxEntryBytes) throw const EtrFormatException('zip_entry_limit_exceeded');
        crc.add(chunk);
        hashSink.add(chunk);
        compressor.add(chunk);
      }
      hashSink.close();
      compressor.close();
      final compressedSize = counter.count - localOffset - 30 - name.length;
      counter.add(_dataDescriptor(crc.result, compressedSize, size));
      if (descriptor != null && (descriptor.size != size || descriptor.sha256 != digestSink.events.toString())) {
        throw const EtrFormatException('entry_descriptor_mismatch');
      }
      central.add(_CentralEntry(name, crc.result, compressedSize, size, localOffset));
      total += size;
      EtrZipSafety.validateLimits(entries: central.length, totalBytes: total, limits: limits);
    }

    final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    final manifestPath = 'etr/manifest.json';
    await addEntry(manifestPath, Stream<List<int>>.value(manifestBytes));
    for (final entry in entries) {
      await addEntry(entry.path, entry.data, descriptor: declared[entry.path]);
    }
    if (seen.length != declared.length) throw const EtrFormatException('manifest_entries_not_written');
    final centralOffset = counter.count;
    for (final item in central) {
      counter.add(_centralHeader(item));
      counter.add(item.name);
      counter.add(_zip64ExtraFor(item));
    }
    final centralSize = counter.count - centralOffset;
    counter.add(_zip64End(central.length, centralSize, centralOffset));
    counter.add(_zipEnd());
    await sink.flush();
    await sink.close();
  }

}

class EtrArchiveValidator {
  const EtrArchiveValidator({this.limits = const EtrLimits()});
  final EtrLimits limits;

  Future<EtrManifest> validate(File file) async {
    final reader = await EtrZipReader.open(file, limits: limits);
    final manifestBytes = await reader.readEntry('etr/manifest.json');
    final manifest = EtrManifest.fromJson(jsonDecode(utf8.decode(manifestBytes)) as Map<String, dynamic>);
    final declared = {for (final entry in manifest.entries) entry.path: entry};
    if (declared.length + 1 != reader.entries.length) throw const EtrFormatException('manifest_archive_count_mismatch');
    for (final entry in reader.entries) {
      if (entry.path == 'etr/manifest.json') continue;
      final descriptor = declared[entry.path];
      if (descriptor == null) throw const EtrFormatException('archive_entry_not_declared');
      final bytes = await reader.readEntry(entry.path);
      if (bytes.length != descriptor.size || crypto.sha256.convert(bytes).toString() != descriptor.sha256) {
        throw const EtrFormatException('entry_integrity_failed');
      }
    }
    return manifest;
  }
}

class EtrZipReader {
  EtrZipReader._(this.file, this.entries, this.limits);
  final File file;
  final List<EtrZipEntry> entries;
  final EtrLimits limits;

  static Future<EtrZipReader> open(File file, {EtrLimits limits = const EtrLimits()}) async {
    final bytes = await file.length();
    if (bytes < 22) throw const EtrFormatException('zip_too_small');
    final handle = await file.open();
    try {
      final tailLength = min(bytes, 1024 * 1024);
      await handle.setPosition(bytes - tailLength);
      final tail = await handle.read(tailLength);
      final eocd = _findSignature(tail, 0x06054b50);
      if (eocd < 0) throw const EtrFormatException('zip_end_missing');
      final centralSize = _u32(tail, eocd + 12);
      final centralOffset = _u32(tail, eocd + 16);
      final count = _u16(tail, eocd + 10);
      var actualCount = count;
      var actualSize = centralSize;
      var actualOffset = centralOffset;
      final zip64 = _findSignature(tail, 0x06064b50);
      if (zip64 >= 0) {
        actualCount = _u64(tail, zip64 + 32).toInt();
        actualSize = _u64(tail, zip64 + 40).toInt();
        actualOffset = _u64(tail, zip64 + 48).toInt();
      }
      EtrZipSafety.validateLimits(entries: actualCount, totalBytes: 0, limits: limits);
      await handle.setPosition(actualOffset);
      final central = await handle.read(actualSize);
      final parsed = <EtrZipEntry>[];
      var cursor = 0;
      for (var i = 0; i < actualCount; i++) {
        if (_u32(central, cursor) != 0x02014b50) throw const EtrFormatException('central_directory_invalid');
        final flags = _u16(central, cursor + 8);
        final method = _u16(central, cursor + 10);
        final compressed = _u32(central, cursor + 20);
        final uncompressed = _u32(central, cursor + 24);
        final nameLength = _u16(central, cursor + 28);
        final extraLength = _u16(central, cursor + 30);
        final commentLength = _u16(central, cursor + 32);
        final attrs = _u32(central, cursor + 38);
        final offset = _u32(central, cursor + 42);
        final name = utf8.decode(central.sublist(cursor + 46, cursor + 46 + nameLength));
        EtrZipSafety.validatePath(name);
        if ((attrs >> 16) & 0xF000 == 0xA000) throw const EtrFormatException('zip_symlink_rejected');
        var actualCompressed = compressed;
        var actualUncompressed = uncompressed;
        var actualLocalOffset = offset;
        final extra = central.sublist(cursor + 46 + nameLength, cursor + 46 + nameLength + extraLength);
        if (compressed == 0xFFFFFFFF || uncompressed == 0xFFFFFFFF || offset == 0xFFFFFFFF) {
          final zipExtra = _zip64Extra(extra);
          var index = 0;
          if (uncompressed == 0xFFFFFFFF) actualUncompressed = _u64(zipExtra, index).toInt();
          if (uncompressed == 0xFFFFFFFF) index += 8;
          if (compressed == 0xFFFFFFFF) { actualCompressed = _u64(zipExtra, index).toInt(); index += 8; }
          if (offset == 0xFFFFFFFF) actualLocalOffset = _u64(zipExtra, index).toInt();
        }
        if (actualUncompressed > limits.maxEntryBytes) throw const EtrFormatException('zip_entry_limit_exceeded');
        if (actualCompressed > 0 && actualUncompressed / actualCompressed > limits.maxCompressionRatio) throw const EtrFormatException('zip_compression_ratio_exceeded');
        parsed.add(EtrZipEntry(name, method, flags, actualCompressed, actualUncompressed, _u32(central, cursor + 16), actualLocalOffset));
        cursor += 46 + nameLength + extraLength + commentLength;
      }
      return EtrZipReader._(file, parsed, limits);
    } finally {
      await handle.close();
    }
  }

  Future<List<int>> readEntry(String path) async {
    final entry = entries.firstWhere((item) => item.path == path, orElse: () => throw const EtrFormatException('zip_entry_missing'));
    final handle = await file.open();
    try {
      await handle.setPosition(entry.localHeaderOffset);
      final header = await handle.read(30);
      final nameLength = _u16(header, 26);
      final extraLength = _u16(header, 28);
      final start = entry.localHeaderOffset + 30 + nameLength + extraLength;
      final source = _readRange(file, start, entry.compressedSize);
      final decoded = entry.method == 0 ? source : entry.method == 8 ? ZLibCodec(raw: true).decoder.bind(source) : throw const EtrFormatException('zip_method_unsupported');
      final result = <int>[];
      try {
        await for (final chunk in decoded) {
          result.addAll(chunk);
          if (result.length > limits.maxEntryBytes) throw const EtrFormatException('zip_entry_limit_exceeded');
        }
      } catch (error) {
        if (error is EtrFormatException) rethrow;
        throw const EtrFormatException('zip_deflate_invalid');
      }
      if (result.length != entry.uncompressedSize || _Crc32.of(result) != entry.crc32) throw const EtrFormatException('zip_crc_failed');
      return result;
    } finally {
      await handle.close();
    }
  }

  Stream<List<int>> openEntryStream(String path) async* {
    final entry = entries.firstWhere((item) => item.path == path, orElse: () => throw const EtrFormatException('zip_entry_missing'));
    final handle = await file.open();
    try {
      await handle.setPosition(entry.localHeaderOffset);
      final header = await handle.read(30);
      final nameLength = _u16(header, 26);
      final extraLength = _u16(header, 28);
      final start = entry.localHeaderOffset + 30 + nameLength + extraLength;
      final source = _readRange(file, start, entry.compressedSize);
      final decoded = entry.method == 0 ? source : entry.method == 8 ? ZLibCodec(raw: true).decoder.bind(source) : throw const EtrFormatException('zip_method_unsupported');
      final crc = _Crc32();
      var size = 0;
      try {
        await for (final chunk in decoded) {
          size += chunk.length;
          if (size > limits.maxEntryBytes) throw const EtrFormatException('zip_entry_limit_exceeded');
          crc.add(chunk);
          yield chunk;
        }
      } catch (error) {
        if (error is EtrFormatException) rethrow;
        throw const EtrFormatException('zip_deflate_invalid');
      }
      if (size != entry.uncompressedSize || crc.result != entry.crc32) throw const EtrFormatException('zip_crc_failed');
    } finally {
      await handle.close();
    }
  }

  Future<String> entrySha256(String path) async {
    final sink = _DigestSink();
    final converter = crypto.sha256.startChunkedConversion(sink);
    await for (final chunk in openEntryStream(path)) {
      converter.add(chunk);
    }
    converter.close();
    return sink.events.toString();
  }
}

class EtrZipEntry {
  const EtrZipEntry(this.path, this.method, this.flags, this.compressedSize, this.uncompressedSize, this.crc32, this.localHeaderOffset);
  final String path;
  final int method;
  final int flags;
  final int compressedSize;
  final int uncompressedSize;
  final int crc32;
  final int localHeaderOffset;
}

class EtrCrypto {
  static Uint8List deriveKey(String password, Uint8List salt, {int iterations = 210000}) {
    if (password.isEmpty || salt.length < 16 || iterations < 100000) {
      throw const EtrFormatException('etr_kdf_parameters_invalid');
    }
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, 32));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Future<void> encryptFile({required File input, required File output, required Uint8List key, required Uint8List nonce, List<int> aad = const []}) async {
    if (key.length != 32 || nonce.length != 12) throw const EtrFormatException('aes_gcm_parameters_invalid');
    final cipher = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List.fromList(aad)));
    final sink = output.openWrite();
    sink.add(nonce);
    await for (final chunk in input.openRead()) {
      final bytes = Uint8List.fromList(chunk);
      final buffer = Uint8List(bytes.length + 32);
      final written = cipher.processBytes(bytes, 0, bytes.length, buffer, 0);
      if (written > 0) sink.add(buffer.sublist(0, written));
    }
    final finalBuffer = Uint8List(32);
    final written = cipher.doFinal(finalBuffer, 0);
    if (written > 0) sink.add(finalBuffer.sublist(0, written));
    await sink.flush();
    await sink.close();
  }

  static Future<void> decryptStreamToFile({required Stream<List<int>> input, required File output, required Uint8List key, List<int> aad = const []}) async {
    if (key.length != 32) throw const EtrFormatException('aes256_key_required');
    final sink = output.openWrite();
    final nonceBytes = <int>[];
    GCMBlockCipher? cipher;
    try {
      await for (final chunk in input) {
        var offset = 0;
        if (cipher == null) {
          final needed = 12 - nonceBytes.length;
          final take = min(needed, chunk.length);
          nonceBytes.addAll(chunk.sublist(0, take));
          offset = take;
          if (nonceBytes.length < 12) continue;
          cipher = GCMBlockCipher(AESEngine())..init(false, AEADParameters(KeyParameter(key), 128, Uint8List.fromList(nonceBytes), Uint8List.fromList(aad)));
        }
        if (offset < chunk.length) {
          final bytes = Uint8List.fromList(chunk.sublist(offset));
          final buffer = Uint8List(bytes.length + 32);
          final written = cipher.processBytes(bytes, 0, bytes.length, buffer, 0);
          if (written > 0) sink.add(buffer.sublist(0, written));
        }
      }
      if (cipher == null) throw const EtrFormatException('encrypted_entry_nonce_missing');
      final finalBuffer = Uint8List(32);
      final written = cipher.doFinal(finalBuffer, 0);
      if (written > 0) sink.add(finalBuffer.sublist(0, written));
      await sink.flush();
    } catch (_) {
      rethrow;
    } finally {
      await sink.close();
    }
  }

  static EtrEncryptedData encrypt(Uint8List plain, Uint8List key, {Uint8List? nonce, List<int> aad = const []}) {
    if (key.length != 32) throw const EtrFormatException('aes256_key_required');
    final iv = nonce ?? Uint8List.fromList(List<int>.generate(12, (_) => Random.secure().nextInt(256)));
    if (iv.length != 12) throw const EtrFormatException('aes_gcm_nonce_required');
    final cipher = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(key), 128, iv, Uint8List.fromList(aad)));
    final output = cipher.process(plain);
    return EtrEncryptedData(iv, Uint8List.fromList(output));
  }

  static Uint8List decrypt(EtrEncryptedData encrypted, Uint8List key, {List<int> aad = const []}) {
    if (key.length != 32) throw const EtrFormatException('aes256_key_required');
    final cipher = GCMBlockCipher(AESEngine())..init(false, AEADParameters(KeyParameter(key), 128, encrypted.nonce, Uint8List.fromList(aad)));
    try {
      return Uint8List.fromList(cipher.process(encrypted.ciphertext));
    } on ArgumentError {
      throw const EtrFormatException('etr_authentication_failed');
    } catch (_) {
      throw const EtrFormatException('etr_authentication_failed');
    }
  }
}

class EtrEncryptedData {
  const EtrEncryptedData(this.nonce, this.ciphertext);
  final Uint8List nonce;
  final Uint8List ciphertext;
}

class _CentralEntry {
  const _CentralEntry(this.name, this.crc, this.compressed, this.uncompressed, this.offset);
  final List<int> name;
  final int crc;
  final int compressed;
  final int uncompressed;
  final int offset;
}

class _CountingSink implements Sink<List<int>> {
  _CountingSink(this.sink);
  final IOSink sink;
  int count = 0;
  @override
  void add(List<int> data) { count += data.length; sink.add(data); }
  @override
  void close() {}
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest digest) => value = digest;
  @override
  void close() {}
  crypto.Digest get events => value!;
}

class _Crc32 {
  int value = 0xFFFFFFFF;
  void add(List<int> bytes) { for (final byte in bytes) { var crc = value ^ byte; for (var i = 0; i < 8; i++) { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1; } value = crc; } }
  int get result => value ^ 0xFFFFFFFF;
  static int of(List<int> bytes) { final crc = _Crc32()..add(bytes); return crc.result; }
}

List<int> _localHeader(int nameLength) => _fixed([0x04034b50, 45, 0x0008, 8, 0, 0, 0, 0, 0, nameLength, 0], [4,2,2,2,2,2,4,4,4,2,2]);
List<int> _dataDescriptor(int crc, int compressed, int uncompressed) => _fixed([0x08074b50, crc, compressed, uncompressed], [4,4,8,8]);
List<int> _centralHeader(_CentralEntry e) => _fixed([0x02014b50, 45, 45, 0x0008, 8, 0, 0, e.crc, 0xFFFFFFFF, 0xFFFFFFFF, e.name.length, 28, 0, 0, 0, 0, 0xFFFFFFFF], [4,2,2,2,2,2,2,4,4,4,2,2,2,2,2,4,4]);
List<int> _zip64End(int count, int size, int offset) => _fixed([0x06064b50, 44, 45, 45, 0, 0, count, count, size, offset], [4,8,2,2,4,4,8,8,8,8]);
List<int> _zipEnd() => _fixed([0x07064b50, 0, 0, 1, 0x06054b50, 0, 0, 0xFFFF, 0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0], [4,4,8,4,4,2,2,2,2,4,4,2]);
List<int> _zip64ExtraFor(_CentralEntry e) => _fixed([1,24,e.uncompressed,e.compressed,e.offset], [2,2,8,8,8]);
List<int> _fixed(List<int> values, List<int> sizes) {
  final out = BytesBuilder();
  for (var i = 0; i < values.length; i++) {
    final value = values[i];
    final size = sizes[i];
    final data = ByteData(size);
    if (size == 2) {
      data.setUint16(0, value, Endian.little);
    } else if (size == 4) {
      data.setUint32(0, value & 0xFFFFFFFF, Endian.little);
    } else {
      data.setUint64(0, value, Endian.little);
    }
    out.add(data.buffer.asUint8List());
  }
  return out.takeBytes();
}
int _u16(List<int> b, int o) => ByteData.sublistView(Uint8List.fromList(b), o, o + 2).getUint16(0, Endian.little);
int _u32(List<int> b, int o) => ByteData.sublistView(Uint8List.fromList(b), o, o + 4).getUint32(0, Endian.little);
int _u64(List<int> b, int o) => ByteData.sublistView(Uint8List.fromList(b), o, o + 8).getUint64(0, Endian.little);
int _findSignature(List<int> b, int signature) { for (var i = b.length - 4; i >= 0; i--) { if (_u32(b, i) == signature) return i; } return -1; }
List<int> _zip64Extra(List<int> extra) { var i = 0; while (i + 4 <= extra.length) { final id = _u16(extra, i); final size = _u16(extra, i + 2); if (id == 1) return extra.sublist(i + 4, i + 4 + size); i += 4 + size; } throw const EtrFormatException('zip64_extra_missing'); }
Stream<List<int>> _readRange(File file, int offset, int length) async* { final handle = await file.open(); try { await handle.setPosition(offset); var remaining = length; while (remaining > 0) { final chunk = await handle.read(min(1024 * 1024, remaining)); if (chunk.isEmpty) throw const EtrFormatException('zip_truncated'); remaining -= chunk.length; yield chunk; } } finally { await handle.close(); } }
