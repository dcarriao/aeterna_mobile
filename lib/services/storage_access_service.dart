import 'package:supabase/supabase.dart';

class StorageAccessService {
  StorageAccessService(
    this.client, {
    Future<String> Function(String bucket, String path, int expiresIn)? signer,
    String Function()? identityProvider,
    Future<void> Function(String bucket, String path, int expiresIn)? auditor,
    void Function(Object error, StackTrace stackTrace)? onAuditError,
  }) : _signer = signer,
       _identityProvider = identityProvider,
       _auditor = auditor,
       _onAuditError = onAuditError;

  final SupabaseClient client;
  final Future<String> Function(String bucket, String path, int expiresIn)?
  _signer;
  final String Function()? _identityProvider;
  final Future<void> Function(String bucket, String path, int expiresIn)?
  _auditor;
  final void Function(Object error, StackTrace stackTrace)? _onAuditError;
  static final Map<String, _CachedSignedUrl> _signedUrls = {};
  static final Map<String, Future<String>> _inFlightSignatures = {};
  static final Map<String, Future<void>> _inFlightAudits = {};
  static int _cacheGeneration = 0;

  static void clearCache() {
    _signedUrls.clear();
    _inFlightSignatures.clear();
    _inFlightAudits.clear();
    _cacheGeneration++;
  }

  static StorageReference resolveReference(
    String value, {
    String? fallbackBucket,
  }) {
    var normalized = value.trim().replaceAll('\\', '/');
    final uri = Uri.tryParse(normalized);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      final parts = uri.pathSegments;
      const markers = <String>{'public', 'authenticated', 'sign', 'download'};
      final marker = parts.indexWhere(markers.contains);
      if (marker >= 0 && parts.length > marker + 2) {
        return StorageReference(
          parts[marker + 1],
          parts.sublist(marker + 2).join('/'),
        );
      }
    }

    normalized = normalized
        .split('?')
        .first
        .split('#')
        .first
        .replaceFirst(RegExp(r'^/+'), '');
    final slash = normalized.indexOf('/');
    if (slash > 0) {
      final candidate = normalized.substring(0, slash);
      if (candidate == 'fotos' ||
          candidate == 'videos' ||
          candidate == 'perfis') {
        return StorageReference(candidate, normalized.substring(slash + 1));
      }
    }
    return StorageReference(fallbackBucket ?? '', normalized);
  }

  static String normalizePath(String path, {String? fallbackBucket}) {
    return resolveReference(path, fallbackBucket: fallbackBucket).path;
  }

  Future<String> signedUrl(
    String bucket,
    String path, {
    int expiresIn = 3600,
    bool awaitAudit = true,
  }) async {
    final reference = resolveReference(path, fallbackBucket: bucket);
    final actualBucket = reference.bucket.isEmpty ? bucket : reference.bucket;
    final normalized = reference.path;
    final identity =
        _identityProvider?.call() ?? client.auth.currentUser?.id ?? 'anonymous';
    final key = '$identity/$actualBucket/$normalized';
    final cached = _signedUrls[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.url;
    }
    final generation = _cacheGeneration;
    final flightKey = '$key/$generation';
    final url = await (_inFlightSignatures[flightKey] ??= _signAndCache(
      flightKey: flightKey,
      cacheKey: key,
      bucket: actualBucket,
      path: normalized,
      expiresIn: expiresIn,
      identity: identity,
      generation: generation,
    ));
    final audit = _inFlightAudits[flightKey] ??= _audit(
      key: flightKey,
      bucket: actualBucket,
      path: normalized,
      expiresIn: expiresIn,
    );
    if (awaitAudit) await audit;
    return url;
  }

  Future<String> _signAndCache({
    required String flightKey,
    required String cacheKey,
    required String bucket,
    required String path,
    required int expiresIn,
    required String identity,
    required int generation,
  }) async {
    try {
      final url = _signer != null
          ? await _signer(bucket, path, expiresIn)
          : await client.storage.from(bucket).createSignedUrl(path, expiresIn);
      if (generation == _cacheGeneration &&
          (_identityProvider?.call() ??
                  client.auth.currentUser?.id ??
                  'anonymous') ==
              identity) {
        _signedUrls[cacheKey] = _CachedSignedUrl(
          url,
          DateTime.now().add(
            Duration(seconds: expiresIn > 10 ? expiresIn - 10 : 1),
          ),
        );
      }
      return url;
    } finally {
      _inFlightSignatures.remove(flightKey);
    }
  }

  Future<void> _audit({
    required String key,
    required String bucket,
    required String path,
    required int expiresIn,
  }) async {
    try {
      if (_auditor != null) {
        await _auditor(bucket, path, expiresIn);
      } else {
        await client.rpc(
          'record_storage_event',
          params: {
            'p_action': 'url_issued',
            'p_bucket': bucket,
            'p_path': path,
            'p_metadata': {'ttl_seconds': expiresIn},
          },
        );
      }
    } catch (error, stackTrace) {
      final onAuditError = _onAuditError;
      if (onAuditError != null) {
        onAuditError(error, stackTrace);
      } else {
        print('[STORAGE_AUDIT] falha ao registrar acesso: $error');
      }
    } finally {
      _inFlightAudits.remove(key);
    }
  }

  String uploadPath({required String owner, required String fileName}) {
    final safeName = fileName.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    return '${normalizePath(owner)}/app_mobile/'
        '${DateTime.now().microsecondsSinceEpoch}_$safeName';
  }

  String uploadPathForUser(int userId, String fileName) =>
      uploadPath(owner: 'usuario_$userId', fileName: fileName);
}

class _CachedSignedUrl {
  const _CachedSignedUrl(this.url, this.expiresAt);

  final String url;
  final DateTime expiresAt;
}

class StorageReference {
  const StorageReference(this.bucket, this.path);

  final String bucket;
  final String path;
}
