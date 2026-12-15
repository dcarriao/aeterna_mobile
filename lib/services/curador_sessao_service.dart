import '../models/curador_sessao.dart';
import '../models/pessoa.dart';

/// Sprint J — Orquestrador da sessão do Curador Contextual.
///
/// Persistência 100% via Supabase (decidido na conversa com o usuário):
///   - Cada turno (user/assistant) é gravado em `curador_mensagens`
///     via RPC `curador_salvar_mensagem`.
///   - A sessão é criada/retomada via `curador_sessoes`.
///   - Quando o usuário finaliza, `curador_finalizar_sessao` é
///     chamada, marcando a sessão como `concluida` e gravando o
///     `contexto_atual` consolidado.
class CuradorSessaoService {
  CuradorSessaoService._();
  static final instance = CuradorSessaoService._();

  /// Retorna a sessão ativa (em_andamento) do usuário logado, ou null.
  Future<CuradorSessao?> obterSessaoAtiva() async {
    if (!PessoaRepository.isConfigured) return null;
    try {
      final rows = await PessoaRepository.supabaseClient
          .from('curador_sessao_ativa_por_usuario')
          .select('*')
          .eq('usuario_id', PessoaRepository.usuarioId)
          .limit(1);
      if (rows.isEmpty) return null;
      return CuradorSessao.fromMap((rows.first as Map).cast<String, dynamic>());
    } catch (e) {
      print('[CuradorSessao] obterSessaoAtiva ERRO: $e');
      return null;
    }
  }

  /// Lista sessões do usuário para consulta do histórico e retomada de uma
  /// sessão ainda em andamento.
  Future<List<CuradorSessao>> listarSessoes() async {
    if (!PessoaRepository.isConfigured) return const [];
    try {
      final rows = await PessoaRepository.supabaseClient
          .from('curador_sessoes')
          .select('*')
          .eq('usuario_id', PessoaRepository.usuarioId)
          .order('atualizado_em', ascending: false);
      return rows
          .map(
            (row) =>
                CuradorSessao.fromMap((row as Map).cast<String, dynamic>()),
          )
          .toList();
    } catch (e) {
      print('[CuradorSessao] listarSessoes ERRO: $e');
      return const [];
    }
  }

  /// Lista todas as mensagens de uma sessão, ordenadas.
  Future<List<CuradorMensagem>> listarMensagens(int sessaoId) async {
    if (!PessoaRepository.isConfigured) return const [];
    try {
      final rows = await PessoaRepository.supabaseClient.rpc(
        'curator_listar_mensagens_page',
        params: {'p_sessao_id': sessaoId, 'p_limit': 100},
      );
      return rows
          .cast<Map<String, dynamic>>()
          .map(CuradorMensagem.fromMap)
          .toList()
          .reversed
          .toList();
    } catch (e) {
      print('[CuradorSessao] listarMensagens ERRO: $e');
      return const [];
    }
  }

  /// Cria uma nova sessão e retorna seu id.
  /// Chamado pela `CuradorScreen` no momento em que o usuário
  /// aceita começar uma nova conversa (sem aproveitar sessão antiga).
  Future<int?> criarSessao({
    String? titulo,
    required String contextoInicial,
    DateTime? dataEvento,
    List<Map<String, String>> pessoas = const [],
    int? memoriaId,
    int? memorialId,
  }) async {
    if (!PessoaRepository.isConfigured) return null;
    try {
      final rows = await PessoaRepository.supabaseClient.rpc(
        'curador_criar_sessao',
        params: {
          'p_titulo': titulo,
          'p_contexto_inicial': contextoInicial,
          'p_data_evento': dataEvento == null
              ? null
              : '${dataEvento.year}-${dataEvento.month.toString().padLeft(2, '0')}-${dataEvento.day.toString().padLeft(2, '0')}',
          'p_pessoas': pessoas,
          'p_memoria_id': memoriaId,
          'p_memorial_id': memorialId,
        },
      );
      return (rows as num?)?.toInt();
    } catch (e) {
      print('[CuradorSessao] criarSessao ERRO: $e');
      return null;
    }
  }

  /// Adiciona uma mensagem (user ou assistant) à sessão. A RPC
  /// `curador_salvar_mensagem` também já atualiza `contexto_atual`
  /// quando `role='user'` e incrementa `total_turnos`.
  Future<void> adicionarMensagem({
    required int sessaoId,
    required CuradorMensagemRole role,
    required String conteudo,
    CuradorMensagemTipo? tipo,
    String? idempotencyKey,
  }) async {
    if (!PessoaRepository.isConfigured) return;
    try {
      await PessoaRepository.supabaseClient.rpc(
        'curador_salvar_mensagem',
        params: {
          'p_sessao_id': sessaoId,
          'p_role': role.valor,
          'p_conteudo': conteudo,
          'p_tipo': tipo?.name,
          'p_chave_idempotencia':
              idempotencyKey ??
              'mobile:$sessaoId:${role.valor}:${DateTime.now().microsecondsSinceEpoch}',
        },
      );
    } catch (e) {
      print('[CuradorSessao] adicionarMensagem ERRO: $e');
    }
  }

  /// Marca a sessão como `concluida` e grava o contexto_atual
  /// consolidado. Chamado quando o usuário decide encerrar a
  /// conversa no Curador.
  Future<void> finalizarSessao({
    required int sessaoId,
    required String contextoAtual,
  }) async {
    if (!PessoaRepository.isConfigured) return;
    try {
      await PessoaRepository.supabaseClient.rpc(
        'curador_finalizar_sessao',
        params: {
          'p_sessao_id': sessaoId,
          'p_contexto_atual': contextoAtual,
          'p_status': 'concluida',
        },
      );
    } catch (e) {
      print('[CuradorSessao] finalizarSessao ERRO: $e');
    }
  }

  /// Cancela a sessão (descartar conversa sem salvar).
  Future<void> cancelarSessao(int sessaoId) async {
    if (!PessoaRepository.isConfigured) return;
    try {
      await PessoaRepository.supabaseClient.rpc(
        'curador_cancelar_sessao',
        params: {'p_sessao_id': sessaoId},
      );
    } catch (e) {
      print('[CuradorSessao] cancelarSessao ERRO: $e');
    }
  }

  /// Vincula uma memória à sessão (chamado pela NovaMemoriaScreen
  /// após salvar a memória final).
  Future<void> vincularMemoria(int sessaoId, int memoriaId) async {
    if (!PessoaRepository.isConfigured) return;
    try {
      await PessoaRepository.supabaseClient
          .from('curador_sessoes')
          .update({'memoria_id': memoriaId})
          .eq('id', sessaoId);
    } catch (e) {
      print('[CuradorSessao] vincularMemoria ERRO: $e');
    }
  }
}
