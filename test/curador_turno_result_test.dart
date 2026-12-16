import 'package:flutter_test/flutter_test.dart';
import 'package:aeterna_mobile/models/curador_turno_result.dart';
import 'package:aeterna_mobile/models/memorial_biography_proposal.dart';

void main() {
  test('decodes structured curator extraction without inventing defaults', () {
    final result = CuradorTurnoResult.fromJson({
      'resposta': 'Que detalhe ficou mais vivo nessa lembrança?',
      'perguntas_complementares': ['Que música tocava?'],
      'lacunas': ['Ainda falta saber o significado do encontro.'],
      'duplicidades': [],
      'contradicoes': ['A data diverge de uma lembrança anterior.'],
      'proposta_biografica':
          'A família se reunia ao redor da mesa aos domingos.',
      'evidencias': 'Relato do colaborador no turno atual.',
      'fontes': ['turno:3', 'autor:pessoa'],
    });

    expect(result.resposta, contains('detalhe'));
    expect(result.propostaBiografica, contains('domingos'));
    expect(result.perguntasComplementares, ['Que música tocava?']);
    expect(result.contradicoes, hasLength(1));
    expect(result.fontes, ['turno:3', 'autor:pessoa']);
  });

  test('decodes proposal audit metadata and clarification state', () {
    final proposal = MemorialBiographyProposal.fromMap({
      'id': 7,
      'memorial_id': 1,
      'proposto_por': 12,
      'biografia_proposta': 'Trecho factual.',
      'status': 'esclarecimento_solicitado',
      'fontes': ['turno:4'],
      'lacunas': ['local'],
      'esclarecimento': 'Qual era o local?',
      'resposta_esclarecimento': null,
    });

    expect(proposal.status, 'esclarecimento_solicitado');
    expect(proposal.fontes, ['turno:4']);
    expect(proposal.esclarecimento, 'Qual era o local?');
  });

  test('renders serialized curator JSON as narrative text', () {
    expect(
      CuradorTurnoResult.textoLegivel(
        '{"resposta":"Eu me senti muito bem naquele momento.","fontes":["turno:3"]}',
      ),
      'Eu me senti muito bem naquele momento.',
    );
    expect(
      CuradorTurnoResult.textoLegivel(
        '{"proposta_biografica":"Trecho factual."}',
      ),
      'Trecho factual.',
    );
  });
}
