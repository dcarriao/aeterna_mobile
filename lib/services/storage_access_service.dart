import 'package:supabase/supabase.dart';

class StorageAccessService {
  StorageAccessService(
    this.client, {
    Future<String> Function(String bucket, String path, int expiresIn)? signer,
    String Function()? identityProvider,
  }) : _signer = signer,
       _identityProvider = identityProvider;

  final SupabaseClient client;
  final Future<String> Function(String bucket, String path, int expiresIn)?
  _signer;
  final String Function()? _identityProvider;
  static final Map<String, _CachedSignedUrl> _signedUrls = {};
  static int _cacheGeneration = 0;

  static void clearCache() {
    _signedUrls.clear();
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
    final url = _signer != null
        ? await _signer(actualBucket, normalized, expiresIn)
        : await client.storage
              .from(actualBucket)
              .createSignedUrl(normalized, expiresIn);
    try {
      await client.rpc(
        'record_storage_event',
        params: {
          'p_action': 'url_issued',
          'p_bucket': actualBucket,
          'p_path': normalized,
          'p_metadata': {'ttl_seconds': expiresIn},
        },
      );
    } catch (_) {
      // Access remains governed by Storage; audit failure must not expose data.
    }
    if (generation == _cacheGeneration &&
        (_identityProvider?.call() ??
                client.auth.currentUser?.id ??
                'anonymous') ==
            identity) {
      _signedUrls[key] = _CachedSignedUrl(
        url,
        DateTime.now().add(Duration(seconds: expiresIn - 10)),
      );
    }
    return url;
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
