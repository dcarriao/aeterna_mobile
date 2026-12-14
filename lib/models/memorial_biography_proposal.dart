class MemorialBiographyProposal {
  const MemorialBiographyProposal({
    required this.id,
    required this.memorialId,
    required this.propostoPor,
    required this.biografiaProposta,
    required this.status,
    this.propostaTipo = 'conhecimento',
    this.biografiaAnterior,
    this.nomePropositor,
    this.motivoRejeicao,
    this.criadoEm,
    this.evidencias,
    this.fontes = const [],
    this.perguntasComplementares = const [],
    this.lacunas = const [],
    this.duplicidades = const [],
    this.contradicoes = const [],
    this.esclarecimento,
    this.respostaEsclarecimento,
    this.publicadaEm,
  });

  final int id;
  final int memorialId;
  final int propostoPor;
  final String biografiaProposta;
  final String status;
  final String propostaTipo;
  final String? biografiaAnterior;
  final String? nomePropositor;
  final String? motivoRejeicao;
  final DateTime? criadoEm;
  final String? evidencias;
  final List<String> fontes;
  final List<String> perguntasComplementares;
  final List<String> lacunas;
  final List<String> duplicidades;
  final List<String> contradicoes;
  final String? esclarecimento;
  final String? respostaEsclarecimento;
  final DateTime? publicadaEm;

  factory MemorialBiographyProposal.fromMap(Map<String, dynamic> map) {
    final pessoa = map['pessoas'] as Map<String, dynamic>?;
    return MemorialBiographyProposal(
      id: (map['id'] as num).toInt(),
      memorialId: (map['memorial_id'] as num).toInt(),
      propostoPor: (map['proposto_por'] as num).toInt(),
      biografiaProposta: map['biografia_proposta'] as String? ?? '',
      status: map['status'] as String? ?? 'pendente',
      propostaTipo: map['proposta_tipo'] as String? ?? 'conhecimento',
      biografiaAnterior: map['biografia_anterior'] as String?,
      nomePropositor: pessoa == null
          ? null
          : '${pessoa['nome'] ?? ''} ${pessoa['sobrenome'] ?? ''}'.trim(),
      motivoRejeicao: map['motivo_rejeicao'] as String?,
      criadoEm: DateTime.tryParse(map['criado_em'] as String? ?? ''),
      evidencias: map['evidencias'] as String?,
      fontes: _strings(map['fontes']),
      perguntasComplementares: _strings(map['perguntas_complementares']),
      lacunas: _strings(map['lacunas']),
      duplicidades: _strings(map['duplicidades']),
      contradicoes: _strings(map['contradicoes']),
      esclarecimento: map['esclarecimento'] as String?,
      respostaEsclarecimento: map['resposta_esclarecimento'] as String?,
      publicadaEm: map['publicada_em'] != null
          ? DateTime.tryParse('${map['publicada_em']}')
          : null,
    );
  }

  static List<String> _strings(dynamic value) {
    if (value is! List) return const [];
    return value.map((item) => item.toString()).toList();
  }
}
