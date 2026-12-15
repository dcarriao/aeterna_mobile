class GenealogicalSuggestion {
  const GenealogicalSuggestion({
    required this.id,
    required this.pessoaReferenciaId,
    required this.pessoaCandidataId,
    required this.tipoSugerido,
    required this.tipoInverso,
    required this.relacaoReferenciaParaCandidata,
    required this.relacaoCandidataParaReferencia,
    required this.natureza,
    required this.fundamentacao,
    required this.evidencias,
    required this.ambiguidades,
    required this.alternativas,
    required this.estado,
    required this.grupoIncompatibilidade,
    required this.condicoes,
    required this.elegivelConfirmacao,
    this.nomeReferencia,
    this.nomeCandidata,
  });

  final int id;
  final int pessoaReferenciaId;
  final int pessoaCandidataId;
  final String tipoSugerido;
  final String tipoInverso;
  final String relacaoReferenciaParaCandidata;
  final String relacaoCandidataParaReferencia;
  final String natureza;
  final String fundamentacao;
  final List<dynamic> evidencias;
  final List<dynamic> ambiguidades;
  final List<dynamic> alternativas;
  final String estado;
  final String? grupoIncompatibilidade;
  final List<dynamic> condicoes;
  final bool elegivelConfirmacao;
  final String? nomeReferencia;
  final String? nomeCandidata;

  factory GenealogicalSuggestion.fromMap(Map<String, dynamic> map) {
    String? nome(Map<String, dynamic> value, String key) {
      final raw = value[key];
      return raw is String && raw.trim().isNotEmpty ? raw.trim() : null;
    }

    return GenealogicalSuggestion(
      id: (map['id'] as num).toInt(),
      pessoaReferenciaId: (map['pessoa_referencia_id'] as num).toInt(),
      pessoaCandidataId: (map['pessoa_candidata_id'] as num).toInt(),
      tipoSugerido: map['tipo_sugerido'] as String? ?? '',
      tipoInverso: map['tipo_inverso'] as String? ?? '',
      relacaoReferenciaParaCandidata:
          map['relacao_referencia_para_candidata'] as String? ?? '',
      relacaoCandidataParaReferencia:
          map['relacao_candidata_para_referencia'] as String? ?? '',
      natureza: map['natureza'] as String? ?? 'possivel',
      fundamentacao: map['fundamentacao'] as String? ?? '',
      evidencias: map['evidencias'] is List ? map['evidencias'] as List : const [],
      ambiguidades:
          map['ambiguidades'] is List ? map['ambiguidades'] as List : const [],
      alternativas:
          map['alternativas'] is List ? map['alternativas'] as List : const [],
      estado: map['estado'] as String? ?? 'pendente',
      grupoIncompatibilidade: map['grupo_incompatibilidade'] as String?,
      condicoes: map['condicoes'] is List ? map['condicoes'] as List : const [],
      elegivelConfirmacao: map['elegivel_confirmacao'] as bool? ?? true,
      nomeReferencia: nome(map, 'nome_referencia'),
      nomeCandidata: nome(map, 'nome_candidata'),
    );
  }

  String get titulo => relacaoCandidataParaReferencia.isNotEmpty
      ? relacaoCandidataParaReferencia
      : tipoSugerido;

  GenealogicalSuggestion withNames({String? referencia, String? candidata}) {
    return GenealogicalSuggestion(
      id: id,
      pessoaReferenciaId: pessoaReferenciaId,
      pessoaCandidataId: pessoaCandidataId,
      tipoSugerido: tipoSugerido,
      tipoInverso: tipoInverso,
      relacaoReferenciaParaCandidata: relacaoReferenciaParaCandidata,
      relacaoCandidataParaReferencia: relacaoCandidataParaReferencia,
      natureza: natureza,
      fundamentacao: fundamentacao,
      evidencias: evidencias,
      ambiguidades: ambiguidades,
      alternativas: alternativas,
      estado: estado,
      grupoIncompatibilidade: grupoIncompatibilidade,
      condicoes: condicoes,
      elegivelConfirmacao: elegivelConfirmacao,
      nomeReferencia: referencia ?? nomeReferencia,
      nomeCandidata: candidata ?? nomeCandidata,
    );
  }
}
