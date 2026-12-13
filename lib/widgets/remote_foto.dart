import 'package:flutter/material.dart';

import '../models/pessoa.dart';
import '../services/storage_access_service.dart';

/// Foto remota (Supabase Storage / URL http) decodificada no tamanho de
/// exibição — evita baixar+decodificar originais de vários MB em listas.
///
/// Não usa `cached_network_image` (risco de deps Android). O [ImageCache]
/// do Flutter já guarda o bitmap redimensionado em memória.
class RemoteFoto extends StatefulWidget {
  const RemoteFoto({
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.errorBuilder,
    this.decodeLogicalWidth,
    this.decodeLogicalHeight,
    this.gaplessPlayback = true,
    super.key,
  });

  /// Avatar circular / miniatura quadrada.
  const RemoteFoto.avatar({
    required this.url,
    required double size,
    this.errorBuilder,
    this.gaplessPlayback = true,
    super.key,
  }) : width = size,
       height = size,
       fit = BoxFit.cover,
       alignment = Alignment.center,
       decodeLogicalWidth = size,
       decodeLogicalHeight = size;

  /// Card de lista (capa ~largura da tela × altura fixa, ou só largura se
  /// [height] for null — ex.: dentro de [AspectRatio]).
  const RemoteFoto.card({
    required this.url,
    this.height = 200,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.topCenter,
    this.errorBuilder,
    this.gaplessPlayback = true,
    super.key,
  }) : width = double.infinity,
       decodeLogicalWidth = null,
       decodeLogicalHeight = null;

  /// Hero / detalhe (contain ou cover, decode limitado à largura da tela).
  const RemoteFoto.hero({
    required this.url,
    this.width = double.infinity,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.errorBuilder,
    this.gaplessPlayback = true,
    super.key,
  }) : decodeLogicalWidth = null,
       decodeLogicalHeight = null;

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final ImageErrorWidgetBuilder? errorBuilder;
  final double? decodeLogicalWidth;
  final double? decodeLogicalHeight;
  final bool gaplessPlayback;

  /// Provider para [DecorationImage] / [CircleAvatar.backgroundImage].
  static ImageProvider provider(
    BuildContext context,
    String url, {
    required double logicalWidth,
    double? logicalHeight,
  }) {
    final resolvida = PessoaRepository.resolverUrlFoto(url) ?? url;
    // Só uma dimensão no ResizeImage — ambas iguais esticam o bitmap.
    final h = (logicalHeight != null && logicalHeight == logicalWidth)
        ? null
        : logicalHeight;
    return ResizeImage(
      NetworkImage(resolvida),
      width: cachePx(context, logicalWidth),
      height: h != null ? cachePx(context, h) : null,
    );
  }

  static int? cachePx(BuildContext context, double? logical) {
    if (logical == null || !logical.isFinite || logical <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Cap evita decode gigante em tablets / telas densas.
    return (logical * dpr).round().clamp(1, 1600);
  }

  @override
  State<RemoteFoto> createState() => _RemoteFotoState();
}

class _RemoteFotoState extends State<RemoteFoto> {
  late Future<String> _resolvedUrl;

  @override
  void initState() {
    super.initState();
    _resolvedUrl = _resolveUrl();
  }

  @override
  void didUpdateWidget(covariant RemoteFoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolvedUrl = _resolveUrl();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _resolvedUrl,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return _placeholder();
        }
        return _buildImage(context, snapshot.data!);
      },
    );
  }

  Future<String> _resolveUrl() async {
    return StorageAccessService(
      PessoaRepository.supabaseClient,
    ).signedUrl('fotos', widget.url, awaitAudit: false);
  }

  Widget _buildImage(BuildContext context, String resolvida) {
    final screenW = MediaQuery.sizeOf(context).width;

    final logicalW =
        widget.decodeLogicalWidth ??
        (widget.width != null && widget.width!.isFinite
            ? widget.width!
            : screenW);
    // NUNCA passar cacheWidth E cacheHeight iguais: o decode ESTICA a
    // imagem para o retângulo exato (fotos de perfil ficam achatadas).
    // Decode só pela largura; BoxFit.cover recorta no viewport quadrado.
    final logicalH =
        (widget.decodeLogicalWidth != null &&
            widget.decodeLogicalHeight != null &&
            widget.decodeLogicalWidth == widget.decodeLogicalHeight)
        ? null
        : widget.decodeLogicalHeight;

    final cw = RemoteFoto.cachePx(context, logicalW);
    final ch = RemoteFoto.cachePx(context, logicalH);

    return Image.network(
      resolvida,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      cacheWidth: cw,
      cacheHeight: ch,
      gaplessPlayback: widget.gaplessPlayback,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        final w = widget.width != null && widget.width!.isFinite
            ? widget.width
            : null;
        final h = widget.height != null && widget.height!.isFinite
            ? widget.height
            : null;
        return _placeholder(width: w, height: h);
      },
      errorBuilder:
          widget.errorBuilder ??
          (context, error, stackTrace) {
            final w = widget.width != null && widget.width!.isFinite
                ? widget.width
                : null;
            final h = widget.height != null && widget.height!.isFinite
                ? widget.height
                : null;
            return _placeholder(width: w, height: h);
          },
    );
  }

  Widget _placeholder({double? width, double? height}) => ColoredBox(
    color: const Color(0xFFF0EAF5),
    child: SizedBox(
      width: width ?? widget.width,
      height: height ?? widget.height,
      child: const Center(
        child: Icon(Icons.image_outlined, color: Color(0xFF6B4C8A), size: 28),
      ),
    ),
  );
}
