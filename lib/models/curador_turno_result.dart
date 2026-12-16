import 'dart:convert';

class CuradorTurnoResult {
  const CuradorTurnoResult({
    required this.resposta,
    this.perguntasComplementares = const [],
    this.lacunas = const [],
    this.duplicidades = const [],
    this.contradicoes = const [],
    this.propostaBiografica,
    this.evidencias,
    this.fontes = const [],
  });

  final String resposta;
  final List<String> perguntasComplementares;
  final List<String> lacunas;
  final List<String> duplicidades;
  final List<String> contradicoes;
  final String? propostaBiografica;
  final String? evidencias;
  final List<String> fontes;

  factory CuradorTurnoResult.fromJson(Map<String, dynamic> json) {
    return CuradorTurnoResult(
      resposta: json['resposta'] as String? ?? '',
      perguntasComplementares: _strings(json['perguntas_complementares']),
      lacunas: _strings(json['lacunas']),
      duplicidades: _strings(json['duplicidades']),
      contradicoes: _strings(json['contradicoes']),
      propostaBiografica: _text(json['proposta_biografica']),
      evidencias: _text(json['evidencias']),
      fontes: _strings(json['fontes']),
    );
  }

  /// Converte respostas estruturadas históricas em texto apresentável sem
  /// perder os campos estruturados usados pelos fluxos internos.
  static String textoLegivel(dynamic value) {
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      for (final chave in const [
        'resposta',
        'pergunta',
        'content',
        'proposta_biografica',
      ]) {
        final texto = textoLegivel(map[chave]);
        if (texto.isNotEmpty) return texto;
      }
      return '';
    }
    if (value is! String) return value?.toString() ?? '';
    final texto = value.trim();
    if (!texto.startsWith('{')) return texto;
    try {
      final decoded = jsonDecode(texto);
      final legivel = textoLegivel(decoded);
      return legivel.isEmpty ? texto : legivel;
    } catch (_) {
      return texto;
    }
  }

  static String? _text(dynamic value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  static List<String> _strings(dynamic value) {
    if (value is! List) return const [];
    return value
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }
}
