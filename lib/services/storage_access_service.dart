import 'package:supabase/supabase.dart';

class StorageAccessService {
  StorageAccessService(
    this.client, {
    Future<String> Function(String bucket, String path, int expiresIn)? signer,
    String Function()? identityProvider,
  })  : _signer = signer,
        _identityProvider = identityProvider;

  final SupabaseClient client;
  final Future<String> Function(String bucket, String path, int expiresIn)? _signer;
  final String Function()? _identityProvider;
  static final Map<String, _CachedSignedUrl> _signedUrls = {};
  static int _cacheGeneration = 0;

  static void clearCache() {
    _signedUrls.clear();
    _cacheGeneration++;
  }

  static String normalizePath(String path) {
    var value = path.trim();
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      final parts = uri.pathSegments;
      final marker = parts.indexOf('public');
      final authenticatedMarker = parts.indexOf('authenticated');
      final index = marker >= 0 ? marker : authenticatedMarker;
      if (index >= 0 && parts.length > index + 2) {
        return parts.sublist(index + 2).join('/');
      }
    }
    final slash = value.indexOf('/');
    if (slash >= 0 && value.substring(0, slash).contains('.')) {
      value = value.substring(slash + 1);
    }
    return value.replaceFirst(RegExp(r'^/+'), '');
  }

  Future<String> signedUrl(String bucket, String path, {int expiresIn = 3600}) async {
    final normalized = normalizePath(path);
    final identity = _identityProvider?.call() ??
        client.auth.currentUser?.id ??
        'anonymous';
    final key = '$identity/$bucket/$normalized';
    final cached = _signedUrls[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.url;
    }
    final generation = _cacheGeneration;
    final url = _signer != null
        ? await _signer(bucket, normalized, expiresIn)
        : await client.storage.from(bucket).createSignedUrl(normalized, expiresIn);
    try {
      await client.rpc('record_storage_event', params: {
        'p_action': 'url_issued',
        'p_bucket': bucket,
        'p_path': normalized,
        'p_metadata': {'ttl_seconds': expiresIn},
      });
    } catch (_) {
      // Access remains governed by Storage; audit failure must not expose data.
    }
    if (generation == _cacheGeneration &&
        (_identityProvider?.call() ?? client.auth.currentUser?.id ?? 'anonymous') ==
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
