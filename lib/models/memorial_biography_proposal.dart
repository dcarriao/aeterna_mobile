class MemorialBiographyProposal {
  const MemorialBiographyProposal({
    required this.id,
    required this.memorialId,
    required this.propostoPor,
    required this.biografiaProposta,
    required this.status,
    this.biografiaAnterior,
    this.nomePropositor,
    this.motivoRejeicao,
    this.criadoEm,
  });

  final int id;
  final int memorialId;
  final int propostoPor;
  final String biografiaProposta;
  final String status;
  final String? biografiaAnterior;
  final String? nomePropositor;
  final String? motivoRejeicao;
  final DateTime? criadoEm;

  factory MemorialBiographyProposal.fromMap(Map<String, dynamic> map) {
    final pessoa = map['pessoas'] as Map<String, dynamic>?;
    return MemorialBiographyProposal(
      id: (map['id'] as num).toInt(),
      memorialId: (map['memorial_id'] as num).toInt(),
      propostoPor: (map['proposto_por'] as num).toInt(),
      biografiaProposta: map['biografia_proposta'] as String? ?? '',
      status: map['status'] as String? ?? 'pendente',
      biografiaAnterior: map['biografia_anterior'] as String?,
      nomePropositor: pessoa == null
          ? null
          : '${pessoa['nome'] ?? ''} ${pessoa['sobrenome'] ?? ''}'.trim(),
      motivoRejeicao: map['motivo_rejeicao'] as String?,
      criadoEm: DateTime.tryParse(map['criado_em'] as String? ?? ''),
    );
  }
}
