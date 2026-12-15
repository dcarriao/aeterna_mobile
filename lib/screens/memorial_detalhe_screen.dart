import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/memorial.dart';
import '../models/contribuicao.dart';
import '../models/memorial_biography_proposal.dart';
import '../models/convite_familiar.dart';
import '../models/memoria.dart';
import '../models/pessoa.dart';
import 'adicionar_relacionamento_screen.dart';
import '../services/pessoa_relacionamento_service.dart';
import '../services/supabase_service.dart';
import '../services/legacy_curator_service.dart';
import '../theme/app_theme.dart';
import '../widgets/remote_foto.dart';
import 'nova_memoria_screen.dart';

class MemorialDetalheScreen extends StatefulWidget {
  const MemorialDetalheScreen({required this.memorial, super.key});

  final Memorial memorial;

  @override
  State<MemorialDetalheScreen> createState() => _MemorialDetalheScreenState();
}

class _MemorialDetalheScreenState extends State<MemorialDetalheScreen>
    with SingleTickerProviderStateMixin {
  // S.9.4d (Item 8) — pessoa humana vinculada: permite definir relações
  // familiares de quem só existe no memorial (jamais pets).
  Pessoa? _pessoaVinculada;

  Future<void> _carregarPessoaVinculada() async {
    if (widget.memorial.id == null) return;
    final p = await PessoaRepository.obterPessoaDoMemorial(widget.memorial.id!);
    if (mounted && p != null && !p.isPet) {
      setState(() => _pessoaVinculada = p);
    }
  }

  Future<void> _definirRelacoes() async {
    final p = _pessoaVinculada;
    if (p == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdicionarRelacionamentoScreen(
          pessoaOrigemId: p.id,
          pessoaOrigemNome: p.nome,
        ),
      ),
    );
  }

  late TabController _tabController;
  final _service = SupabaseService.instance;

  List<Memoria> _memoriasOficiais = [];
  List<Contribuicao> _contribuicoes = [];
  List<MemorialBiographyProposal> _propostasBiografia = [];
  List<Map<String, dynamic>> _historicoPendente = [];
  List<Pessoa> _todasPessoas = [];
  List<int> _pessoasVinculadas = [];
  Map<int, String> _relacaoPorPessoaId = {};
  List<Colaborador> _colaboradores = [];
  bool _carregandoLembrancas = false;
  late String _biografiaAtual = widget.memorial.biografia;

  // ── Papéis e permissões (Sprint Vínculos Familiares) ──
  PapelColaborador? _meuPapel;

  bool get _souDono => widget.memorial.usuarioId == SupabaseService.usuarioId;
  // A biografia consolidada e sua publicação continuam exclusivas do dono.
  // Colaboradores, inclusive editors, usam o fluxo de proposta/aprovação.
  bool get _possoEditar => _souDono;
  bool get _possoProporBiografia =>
      _souDono ||
      _meuPapel != null ||
      _pessoasVinculadas.contains(PessoaRepository.usuarioId);
  bool get _possoContribuir =>
      _souDono ||
      _meuPapel == PapelColaborador.editor ||
      _meuPapel == PapelColaborador.colaborador;

  /// Pessoa representada pelo memorial + qualquer falecido: nunca entram
  /// em "Compartilhado com" nem no picker de compartilhamento.
  Set<int> get _idsExcluirDoCompartilhamento {
    final ids = <int>{};
    final representada = _pessoaVinculada;
    if (representada != null) ids.add(representada.id);
    for (final p in _todasPessoas) {
      if (p.falecido) ids.add(p.id);
    }
    return ids;
  }

  // IA Chat — histórico COMPARTILHADO do memorial (memoriais.conversa_curador).
  // `_historicoCompleto`: tudo persistido + enviado ao modelo (contexto).
  // `_conversaUi`: só o turno atual / boas-vindas — NÃO despeja o histórico.
  final List<Map<String, String>> _historicoCompleto = [];
  final List<Map<String, String>> _conversaUi = [];
  final _chatController = TextEditingController();
  final _chatScrollController = ScrollController();
  bool _enviandoChat = false;
  bool _carregandoConversa = true;
  bool _gerandoBiografia = false;
  String? _biografiaIdempotencyKey;
  String _meuNomeCurador = '';

  static Map<String, String> _msgBoasVindas(String nomeMemorial) => {
    'role': 'assistant',
    'content':
        'Olá, sou o Curador de Memórias de $nomeMemorial. Estou aqui para preservar seu legado, contar suas histórias e responder perguntas sobre sua vida e seus valores. Sobre o que você gostaria de lembrar hoje?',
  };

  @override
  void initState() {
    super.initState();
    _carregarPessoaVinculada();
    _tabController = TabController(length: 4, vsync: this);
    _carregarDados();
    _carregarConversaCuradorCompartilhada();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _chatController.dispose();
    _chatScrollController.dispose();
    super.dispose();
  }

  Future<void> _carregarConversaCuradorCompartilhada() async {
    final memorialId = widget.memorial.id;
    final dados = await PessoaRepository.obterUsuario();
    final meuNome = dados == null
        ? ''
        : '${dados['nome'] ?? ''} ${dados['sobrenome'] ?? ''}'.trim();

    List<Map<String, String>> historico = const [];
    List<Map<String, String>> historicoModerno = const [];
    if (memorialId != null && _service.isConfigured) {
      final bundle = await _service.carregarHistoricoCuradorMemorial(
        memorialId,
      );
      final legacy = bundle['legacy'];
      if (legacy is List) {
        historico = legacy
            .whereType<Map>()
            .map(
              (item) => {
                'role': '${item['role'] ?? ''}',
                'content': '${item['content'] ?? ''}',
                if (item['autor_id'] != null)
                  'usuario_id': '${item['autor_id']}',
                if (item['autor_nome'] != null)
                  'usuario_nome': '${item['autor_nome']}',
                'historico_origem': 'legado',
              },
            )
            .where(
              (item) => item['role']!.isNotEmpty && item['content']!.isNotEmpty,
            )
            .toList();
      }
      final sessions = bundle['modern_sessions'];
      if (sessions is List) {
        historicoModerno = sessions
            .whereType<Map>()
            .expand((session) {
              final messages = session['messages'];
              if (messages is! List) return const <Map<String, String>>[];
              return messages.whereType<Map>().map(
                (item) => {
                  'role': '${item['role'] ?? ''}',
                  'content': '${item['content'] ?? ''}',
                  if (item['autor_id'] != null)
                    'usuario_id': '${item['autor_id']}',
                  'historico_origem': 'sessao:${session['session_id']}',
                },
              );
            })
            .where(
              (item) => item['role']!.isNotEmpty && item['content']!.isNotEmpty,
            )
            .toList();
      }
    }

    if (!mounted) return;

    final welcome = _msgBoasVindas(widget.memorial.nome);
    setState(() {
      _meuNomeCurador = meuNome;
      _historicoCompleto
        ..clear()
        ..addAll(historico.isNotEmpty ? historico : [welcome]);
      // A UI preserva a origem e mostra ambos os históricos sem regravá-los.
      _conversaUi
        ..clear()
        ..addAll([
          ...historico,
          ...historicoModerno,
          if (historico.isEmpty && historicoModerno.isEmpty) welcome,
        ]);
      _carregandoConversa = false;
    });

    // Uma tela vazia não altera o histórico legado. Só turnos enviados pelo
    // usuário são persistidos em `conversa_curador`.
  }

  Future<void> _persistirConversaCurador() async {
    final memorialId = widget.memorial.id;
    if (memorialId == null || !_service.isConfigured) return;
    await _service.salvarConversaCuradorMemorial(
      memorialId,
      List<Map<String, String>>.from(_historicoCompleto),
    );
  }

  Future<void> _carregarDados() async {
    if (!_service.isConfigured) return;
    setState(() => _carregandoLembrancas = true);
    try {
      // Consultas independentes em paralelo para evitar bloquear a tela em
      // memoriais com muitas contribuições e histórico.
      final iniciais = await Future.wait([
        _service.listarContribuicoes(widget.memorial.id!),
        _service.listarPropostasBiografia(widget.memorial.id!),
        _service.listarHistoricoCuradorPendente(widget.memorial.id!),
        _service.obterBiografiaMemorial(widget.memorial.id!),
      ]);
      final contribs = iniciais[0] as List<Contribuicao>;
      final propostas = iniciais[1] as List<MemorialBiographyProposal>;
      final historicoPendente = iniciais[2] as List<Map<String, dynamic>>;
      final biografia = iniciais[3] as String?;

      // 2. Listar memórias oficiais e cruzar os vínculos
      final consultas = <Future<dynamic>>[
        _service.listarMemorias(),
        _service.listarIdsMemoriasDoMemorial(widget.memorial.id!),
        PessoaRepository.listarVinculos(),
        PessoaRepository.listar(),
        PessoaRepository.obterPessoasDoMemorial(widget.memorial.id!),
      ];
      if (!_souDono) {
        consultas.add(
          PessoaRepository.obterMeuPapelNoConteudo(
            'memorial',
            widget.memorial.id!,
          ),
        );
      } else {
        consultas.add(Future.value(null));
      }
      if (_souDono) {
        consultas.add(
          PessoaRepository.listarColaboradoresDoConteudo(
            'memorial',
            widget.memorial.id!,
          ),
        );
      } else {
        consultas.add(Future.value(<Colaborador>[]));
      }
      final resultados = await Future.wait(consultas);
      final todasMemorias = resultados[0] as List<Memoria>;
      final memoriaIdsAssociadas = resultados[1] as Set<int>;
      final vinculos = resultados[2] as Map<int, List<int>>;
      final pessoas = resultados[3] as List<Pessoa>;
      final vinculados = resultados[4] as List<Pessoa>;
      final papel = resultados[5] as PapelColaborador?;
      final colaboradores = resultados[6] as List<Colaborador>;

      // Buscar pessoas com mesmo nome para cruzamento resiliente
      final pessoasComMesmoNome = pessoas
          .where(
            (p) =>
                p.nome.trim().toLowerCase() ==
                widget.memorial.nome.trim().toLowerCase(),
          )
          .map((p) => p.id)
          .toSet();

      final oficiais = todasMemorias.where((m) {
        if (m.id == null) return false;
        final pessoasIds = vinculos[m.id];
        if (pessoasIds == null) return false;

        final matchesName = pessoasIds.any(
          (id) => pessoasComMesmoNome.contains(id),
        );

        return memoriaIdsAssociadas.contains(m.id) || matchesName;
      }).toList();

      // Papel do usuário logado neste memorial (dono é inferido separadamente
      // via `_souDono`; aqui só resolvemos o papel de colaborador real).
      if (mounted) {
        // Carrega rótulos via query oficial: pessoa_a_id = usuarioId → relacao_b_para_a
        final contatos = await PessoaRelacionamentoService.instance
            .listarContatos(pessoaId: PessoaRepository.usuarioId);
        final relMap = <int, String>{};
        for (final c in contatos) {
          final id = c['pessoa_b_id'] as int;
          final rotulo = c['relacao_b_para_a'] as String? ?? '';
          if (rotulo.isNotEmpty) relMap[id] = rotulo;
        }
        setState(() {
          _contribuicoes = contribs;
          _propostasBiografia = propostas;
          _historicoPendente = historicoPendente;
          if (biografia != null) _biografiaAtual = biografia;
          _memoriasOficiais = oficiais;
          _todasPessoas = pessoas;
          _pessoasVinculadas = vinculados.map((p) => p.id).toList();
          _relacaoPorPessoaId = relMap;
          _meuPapel = papel;
          _colaboradores = colaboradores;
          _carregandoLembrancas = false;
        });
      }
    } catch (e) {
      print('Erro ao carregar dados do memorial: $e');
      if (mounted) setState(() => _carregandoLembrancas = false);
    }
  }

  String _formatarData(DateTime data) {
    return '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year}';
  }

  int get _countPendentes => _contribuicoes.where((c) => c.pendente).length;

  Future<void> _moderar(Contribuicao c, bool aprovado) async {
    if (!_souDono) return;
    try {
      await _service.moderarContribuicao(
        c.id!,
        aprovado,
        avaliadoPor: SupabaseService.usuarioId,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            aprovado
                ? 'Contribuição aprovada com sucesso.'
                : 'Contribuição rejeitada.',
          ),
        ),
      );
      _carregarDados();
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao moderar: $e')));
    }
  }

  Future<void> _excluirMemorial() async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Excluir Memorial',
          style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Tem certeza que deseja excluir permanentemente este memorial e todas as suas contribuições? Esta ação não pode ser desfeita.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Color(0xFF9B949D)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Excluir',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmar == true && mounted) {
      try {
        await _service.excluirMemorial(widget.memorial.id!);
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      } catch (e) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao excluir memorial: $e')));
      }
    }
  }

  Future<void> _abrirCompartilharMemorial() async {
    if (!mounted) return;

    final excluir = _idsExcluirDoCompartilhamento;
    final selecionadasShare = _pessoasVinculadas
        .where((id) => !excluir.contains(id))
        .toSet();

    final resultado = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return PessoaPickerSheet(
          selecionadas: selecionadasShare,
          titulo: 'Convidar Familiares',
          excluirIds: excluir,
          excluirFalecido: true,
        );
      },
    );

    if (resultado != null && mounted) {
      setState(() {
        _carregandoLembrancas = true;
      });
      try {
        // Preserva o falecido representado (e outros falecidos já ligados)
        // em memorial_pessoas — não são "compartilhados", só vínculo do memorial.
        final preservar = <int>{
          ..._pessoasVinculadas.where(excluir.contains),
          if (_pessoaVinculada != null) _pessoaVinculada!.id,
        };
        final idsFinais = <int>{...resultado, ...preservar}.toList();
        await PessoaRepository.atualizarPessoasDoMemorial(
          widget.memorial.id!,
          idsFinais,
        );
        // Garante direito de VISUALIZAÇÃO via conteudo_colaboradores
        // (memorial_pessoas sozinho falhava para alguns convidados).
        for (final pid in resultado) {
          if (pid == SupabaseService.usuarioId) continue;
          if (excluir.contains(pid)) continue;
          try {
            await PessoaRepository.concederPermissaoConteudo(
              tipoConteudo: 'memorial',
              conteudoId: widget.memorial.id!,
              usuarioIdColaborador: pid,
              papel: PapelColaborador.leitor,
            );
          } catch (e) {
            print('[Memorial] conceder leitor pessoa_id=$pid ERRO: $e');
          }
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Compartilhamento do memorial atualizado com sucesso! Seus convidados agora podem ver e enviar lembranças.',
              ),
            ),
          );
        }
        _carregarDados();
      } catch (e) {
        if (mounted) {
          setState(() {
            _carregandoLembrancas = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao atualizar compartilhamento: $e')),
          );
        }
      }
    }
  }

  /// Abre o gerenciamento de permissões reais (colaboradores de conta) sobre
  /// este memorial: dono escolhe familiares vinculados (contas reais) e
  /// define o papel de cada um, ou convida por e-mail alguém novo já com um
  /// papel sugerido.
  Future<void> _gerenciarColaboradores() async {
    if (!_souDono || widget.memorial.id == null) return;
    final alterou = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _GerenciarColaboradoresSheet(
        tipoConteudo: 'memorial',
        conteudoId: widget.memorial.id!,
        colaboradoresAtuais: _colaboradores,
      ),
    );
    if (alterou == true) {
      _carregarDados();
    }
  }

  /// Edição direta da biografia consolidada — exclusiva do proprietário.
  Future<void> _editarBiografia() async {
    if (!_possoEditar || widget.memorial.id == null) return;
    final controller = TextEditingController(text: _biografiaAtual);
    final novoTexto = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Editar biografia',
          style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.bold),
        ),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Color(0xFF9B949D)),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: AppColors.roxo),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );

    if (novoTexto != null && novoTexto.isNotEmpty && mounted) {
      try {
        await _service.atualizarBiografiaMemorial(
          widget.memorial.id!,
          novoTexto,
        );
        if (mounted) {
          setState(() => _biografiaAtual = novoTexto);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Biografia atualizada com sucesso.')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao atualizar biografia: $e')),
          );
        }
      }
    }
  }

  Future<void> _proporBiografia() async {
    if (!_possoProporBiografia || widget.memorial.id == null) return;
    final controller = TextEditingController(text: _biografiaAtual);
    final texto = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Propor enriquecimento'),
        content: TextField(
          controller: controller,
          maxLines: 10,
          decoration: const InputDecoration(
            hintText: 'Escreva uma versão enriquecida da biografia',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Enviar proposta'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (texto == null || texto.isEmpty || !mounted) return;
    try {
      await _service.criarPropostaBiografia(
        memorialId: widget.memorial.id!,
        biografia: texto,
      );
      await _carregarDados();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Proposta enviada ao proprietário.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao enviar proposta: $e')));
      }
    }
  }

  Future<void> _avaliarProposta(
    MemorialBiographyProposal proposta,
    bool aprovar,
  ) async {
    if (!_souDono) return;
    try {
      if (aprovar) {
        await _service.aprovarPropostaBiografia(proposta.id);
      } else {
        await _service.rejeitarPropostaBiografia(proposta.id);
      }
      await _carregarDados();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao avaliar proposta: $e')));
      }
    }
  }

  Future<String?> _pedirTexto(String titulo, String inicial) async {
    final controller = TextEditingController(text: inicial);
    final texto = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Enviar'),
          ),
        ],
      ),
    );
    controller.dispose();
    return texto;
  }

  Future<void> _editarProposta(MemorialBiographyProposal proposta) async {
    if (!_souDono) return;
    final texto = await _pedirTexto(
      'Editar proposta',
      proposta.biografiaProposta,
    );
    if (texto == null || texto.isEmpty) return;
    await _service.editarPropostaBiografia(proposta.id, texto);
    await _carregarDados();
  }

  Future<void> _solicitarEsclarecimento(
    MemorialBiographyProposal proposta,
  ) async {
    if (!_souDono) return;
    final texto = await _pedirTexto('Solicitar esclarecimento', '');
    if (texto == null || texto.isEmpty) return;
    await _service.solicitarEsclarecimentoProposta(proposta.id, texto);
    await _carregarDados();
  }

  Future<void> _responderEsclarecimento(
    MemorialBiographyProposal proposta,
  ) async {
    if (proposta.propostoPor != PessoaRepository.usuarioId) return;
    final texto = await _pedirTexto(
      'Responder esclarecimento',
      proposta.esclarecimento ?? '',
    );
    if (texto == null || texto.isEmpty) return;
    await _service.responderEsclarecimentoProposta(proposta.id, texto);
    await _carregarDados();
  }

  Future<void> _reverterProposta(MemorialBiographyProposal proposta) async {
    if (!_souDono) return;
    try {
      await _service.reverterPropostaBiografia(proposta.id);
      await _carregarDados();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao reverter proposta: $e')),
        );
      }
    }
  }

  Future<void> _publicarProposta(MemorialBiographyProposal proposta) async {
    if (!_souDono || proposta.status != 'aprovada') return;
    try {
      await _service.publicarPropostaBiografia(proposta.id);
      await _carregarDados();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nova versão publicada na biografia.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao publicar narrativa: $e')),
        );
      }
    }
  }

  Future<void> _gerarBiografiaIntegral() async {
    final memorialId = widget.memorial.id;
    if (!_souDono || memorialId == null || _gerandoBiografia) return;
    final idempotencyKey = _biografiaIdempotencyKey ??=
        'mobile:biografia-integral:$memorialId:${DateTime.now().microsecondsSinceEpoch}';
    setState(() => _gerandoBiografia = true);
    try {
      final proposta = await LegacyCuratorService.instance
          .gerarBiografiaIntegral(
            memorialId: memorialId,
            idempotencyKey: idempotencyKey,
          );
      if (proposta == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Não foi possível gerar a biografia integral.'),
            ),
          );
        }
      } else {
        if (mounted) {
          setState(() {
            final index = _propostasBiografia.indexWhere(
              (item) => item.id == proposta.id,
            );
            if (index >= 0) {
              _propostasBiografia[index] = proposta;
            } else {
              _propostasBiografia = [..._propostasBiografia, proposta];
            }
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Nova proposta integral gerada para revisão.'),
            ),
          );
          // O retorno da Edge já contém a proposta persistida; o read-back é
          // apenas uma atualização posterior e não bloqueia sua apresentação.
          _carregarDados();
        }
        _biografiaIdempotencyKey = null;
      }
    } on CuratorRequestException catch (e) {
      if (mounted) {
        final mensagem = switch (e.statusCode) {
          400 => 'Verifique os dados do memorial e tente novamente.',
          401 || 403 => 'Você não tem autorização para gerar esta biografia.',
          422 => 'A Edge não retornou uma biografia integral válida.',
          429 => 'Muitas tentativas. Tente novamente em instantes.',
          _ => 'O Curador está indisponível no momento.',
        };
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(mensagem)));
      }
    } finally {
      if (mounted) setState(() => _gerandoBiografia = false);
    }
  }

  Future<void> _processarHistoricoPendente(Map<String, dynamic> fonte) async {
    final sourceKey = '${fonte['source_key'] ?? ''}'.trim();
    if (sourceKey.isEmpty) return;
    try {
      await LegacyCuratorService.instance.extrairHistoricoMemorial(
        memorialId: widget.memorial.id!,
        sourceKey: sourceKey,
      );
      await _carregarDados();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fonte histórica processada.')),
        );
      }
    } on CuratorRequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Não foi possível processar a fonte (${e.statusCode}).',
            ),
          ),
        );
      }
    }
  }

  Future<void> _abrirNovaContribuicao() async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _NovaContribuicaoScreen(
          memorialId: widget.memorial.id!,
          usuarioDonoId: widget.memorial.usuarioId,
        ),
      ),
    );
    if (result == true) {
      _carregarDados();
    }
  }

  Future<void> _abrirNovaMemoriaDoMemorial() async {
    final memoria = await Navigator.of(context).push<Memoria>(
      MaterialPageRoute(
        builder: (_) => NovaMemoriaScreen(
          participantesIniciais: _pessoasVinculadas,
          onSalvar: (rascunho) =>
              SupabaseService.instance.salvarMemoriaComFoto(rascunho),
        ),
      ),
    );
    if (memoria?.id == null) return;
    try {
      await _service.associarMemoriaAoMemorial(
        memoriaId: memoria!.id!,
        memorialId: widget.memorial.id!,
      );
      await _carregarDados();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Memória salva, mas não foi vinculada: $e')),
        );
      }
    }
  }

  Future<void> _enviarMensagemChat() async {
    final texto = _chatController.text.trim();
    if (texto.isEmpty || _enviandoChat || _carregandoConversa) return;

    final msgUser = <String, String>{
      'role': 'user',
      'content': texto,
      'usuario_id': '${PessoaRepository.usuarioId}',
      if (_meuNomeCurador.isNotEmpty) 'usuario_nome': _meuNomeCurador,
    };

    setState(() {
      // UI: só o turno atual (limpa turnos anteriores da sessão visual).
      _conversaUi
        ..clear()
        ..add(Map<String, String>.from(_msgBoasVindas(widget.memorial.nome)))
        ..add(msgUser);
      _historicoCompleto.add(msgUser);
      _chatController.clear();
      _enviandoChat = true;
    });

    _rolarChatAoFim();
    await _persistirConversaCurador();

    try {
      // Compilar contexto dinâmico da história de vida do falecido
      final historias = <String>[];
      for (final m in _memoriasOficiais) {
        historias.add('Memória "${m.titulo}": ${m.contexto}');
      }
      for (final c in _contribuicoes.where((c) => c.aprovado)) {
        historias.add(
          'Lembrança de ${c.usuarioContribuidorNome}: ${c.texto ?? ''}',
        );
      }

      // Modelo recebe TODO o histórico persistido (sem a 1ª boas-vindas).
      final historicoParaModelo = _historicoCompleto
          .where((m) => m['role'] == 'user' || m['role'] == 'assistant')
          .skip(1)
          .map((m) => {'role': m['role']!, 'content': m['content']!})
          .toList();

      final resultado = await LegacyCuratorService.instance.conversarMemorial(
        memorialId: widget.memorial.id!,
        nome: widget.memorial.nome,
        parentesco: widget.memorial.parentesco,
        biografiaAprovada: _biografiaAtual,
        memoriasEContribuicoes: historias,
        historicoConversa: historicoParaModelo,
        mensagem: texto,
      );

      // O proprietario tambem recebe a proposta pendente e decide se ela
      // entra na biografia vigente; responder como dono nao publica sozinho.
      if (resultado?.propostaBiografica != null) {
        await _service.criarPropostaBiografia(
          memorialId: widget.memorial.id!,
          biografia: resultado!.propostaBiografica!,
          evidencias: resultado.evidencias,
          fontes: resultado.fontes,
          perguntasComplementares: resultado.perguntasComplementares,
          lacunas: resultado.lacunas,
          duplicidades: resultado.duplicidades,
          contradicoes: resultado.contradicoes,
        );
        await _carregarDados();
      }

      final resposta = resultado == null
          ? 'Desculpe, tive um contratempo para acessar a memória do curador.'
          : [
              resultado.resposta,
              if (resultado.perguntasComplementares.isNotEmpty)
                resultado.perguntasComplementares.join('\n'),
            ].where((item) => item.trim().isNotEmpty).join('\n\n');

      final msgAssistant = <String, String>{
        'role': 'assistant',
        'content': resposta,
      };

      if (mounted) {
        setState(() {
          _conversaUi.add(msgAssistant);
          _historicoCompleto.add(msgAssistant);
          _enviandoChat = false;
        });
        _rolarChatAoFim();
        await _persistirConversaCurador();
      }
    } catch (e) {
      final msgErro = <String, String>{
        'role': 'assistant',
        'content': 'Desculpe, ocorreu um erro de conexão com o curador.',
      };
      if (mounted) {
        setState(() {
          _conversaUi.add(msgErro);
          _historicoCompleto.add(msgErro);
          _enviandoChat = false;
        });
        _rolarChatAoFim();
        await _persistirConversaCurador();
      }
    }
  }

  void _rolarChatAoFim() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final aprovadas = _contribuicoes.where((c) => c.aprovado).toList();

    return Scaffold(
      backgroundColor: AppColors.fundo,
      appBar: AppBar(
        title: Text(
          widget.memorial.nome,
          style: const TextStyle(
            color: AppColors.roxo,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        backgroundColor: AppColors.fundo,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppColors.roxo),
        actions: [
          // S.9.4d — definir relações do humano homenageado
          if (_pessoaVinculada != null)
            IconButton(
              tooltip: 'Definir relações familiares',
              icon: const Icon(Icons.diversity_3, color: AppColors.roxo),
              onPressed: _definirRelacoes,
            ),
          if (_souDono) ...[
            IconButton(
              icon: const Icon(
                Icons.admin_panel_settings_outlined,
                color: AppColors.roxo,
              ),
              onPressed: _gerenciarColaboradores,
              tooltip: 'Gerenciar Colaboradores',
            ),
            IconButton(
              icon: const Icon(Icons.group_add_outlined, color: AppColors.roxo),
              onPressed: _abrirCompartilharMemorial,
              tooltip: 'Vincular pessoas',
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              onPressed: _excluirMemorial,
              tooltip: 'Excluir Memorial',
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                // Header do Memorial com Resumo Rápido
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  color: AppColors.fundo,
                  child: Row(
                    children: [
                      Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0EAF5),
                          borderRadius: BorderRadius.circular(40),
                          border: Border.all(color: AppColors.borda, width: 2),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child:
                            widget.memorial.fotoUrl != null &&
                                widget.memorial.fotoUrl!.isNotEmpty
                            ? RemoteFoto.avatar(
                                url: widget.memorial.fotoUrl!,
                                size: 80,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.favorite_outline,
                                  color: AppColors.roxo,
                                  size: 32,
                                ),
                              )
                            : const Icon(
                                Icons.favorite_outline,
                                color: AppColors.roxo,
                                size: 32,
                              ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.memorial.nome,
                              style: const TextStyle(
                                color: AppColors.roxo,
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              widget.memorial.parentesco,
                              style: const TextStyle(
                                color: AppColors.dourado,
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const Icon(
                                  Icons.favorite,
                                  size: 14,
                                  color: AppColors.dourado,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${_formatarData(widget.memorial.dataNascimento)} - ${_formatarData(widget.memorial.dataFalecimento)}',
                                  style: const TextStyle(
                                    color: Color(0xFF7A7280),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // TabBar Customizada
                TabBar(
                  controller: _tabController,
                  indicatorColor: AppColors.dourado,
                  labelColor: AppColors.roxo,
                  unselectedLabelColor: const Color(0xFF9B949D),
                  labelStyle: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                  tabs: [
                    const Tab(text: 'Biografia'),
                    const Tab(text: 'Lembranças'),
                    Tab(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text('Moderar'),
                          if (_souDono && _countPendentes > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                color: Colors.redAccent,
                                shape: BoxShape.circle,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 16,
                                minHeight: 16,
                              ),
                              child: Text(
                                '$_countPendentes',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Tab(text: 'Curador IA'),
                  ],
                ),

                // Conteúdo das Abas
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildAbaBiografia(),
                      _buildAbaLembrancas(aprovadas),
                      _buildAbaModeracao(),
                      _buildAbaCuradorIA(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── ABA 1: BIOGRAFIA ──
  Widget _buildPropostasBiografiaPendentes() {
    final pendentes = _propostasBiografia
        .where((proposta) => proposta.status == 'pendente')
        .toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.dourado),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.fact_check_outlined, color: AppColors.dourado),
              SizedBox(width: 8),
              Text(
                'Propostas para revisar',
                style: TextStyle(
                  color: AppColors.roxo,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final proposta in pendentes) ...[
            Text(
              proposta.biografiaProposta,
              style: const TextStyle(color: AppColors.roxo, height: 1.45),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => _avaliarProposta(proposta, false),
                  child: const Text('Rejeitar'),
                ),
                TextButton(
                  onPressed: () => _solicitarEsclarecimento(proposta),
                  child: const Text('Esclarecer'),
                ),
                TextButton(
                  onPressed: () => _editarProposta(proposta),
                  child: const Text('Editar'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _avaliarProposta(proposta, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.roxo,
                  ),
                  child: const Text('Aprovar fato'),
                ),
              ],
            ),
            if (proposta != pendentes.last) const Divider(height: 24),
          ],
        ],
      ),
    );
  }

  Widget _buildMinhasPropostasBiografia() {
    final minhas = _propostasBiografia
        .where((p) => p.propostoPor == PessoaRepository.usuarioId)
        .toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Minhas propostas',
            style: TextStyle(
              color: AppColors.roxo,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (final proposta in minhas) ...[
            Text(
              proposta.biografiaProposta,
              style: const TextStyle(height: 1.4),
            ),
            const SizedBox(height: 4),
            Text(
              proposta.status,
              style: const TextStyle(
                color: AppColors.dourado,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (proposta.status == 'esclarecimento_solicitado')
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: () => _responderEsclarecimento(proposta),
                  child: const Text('Responder'),
                ),
              ),
            if (proposta != minhas.last) const Divider(height: 22),
          ],
        ],
      ),
    );
  }

  Widget _buildPropostasBiografiaAprovadas() {
    final aprovadas = _propostasBiografia
        .where((proposta) => proposta.status == 'aprovada')
        .toList();
    if (aprovadas.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Conhecimentos e biografias aprovados',
            style: TextStyle(
              color: AppColors.roxo,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (final proposta in aprovadas) ...[
            Text(
              proposta.biografiaProposta,
              style: const TextStyle(height: 1.4),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                children: [
                  if (_souDono &&
                      proposta.propostaTipo == 'biografia_integral' &&
                      proposta.publicadaEm == null)
                    FilledButton.tonal(
                      onPressed: () => _publicarProposta(proposta),
                      child: const Text('Publicar na biografia'),
                    ),
                  if (proposta.publicadaEm != null)
                    TextButton(
                      onPressed: () => _reverterProposta(proposta),
                      child: const Text('Reverter este enriquecimento'),
                    ),
                ],
              ),
            ),
            if (proposta != aprovadas.last) const Divider(height: 22),
          ],
        ],
      ),
    );
  }

  Widget _buildAbaBiografia() {
    final sharedPessoas = _todasPessoas
        .where(
          (p) =>
              _pessoasVinculadas.contains(p.id) &&
              !_idsExcluirDoCompartilhamento.contains(p.id),
        )
        .toList();
    final colaboradoresVisiveis = _colaboradores
        .where((c) => !_idsExcluirDoCompartilhamento.contains(c.usuarioId))
        .toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borda),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.auto_stories_outlined,
                    color: AppColors.dourado,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Sua História de Vida',
                      style: TextStyle(
                        color: AppColors.roxo,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (_possoEditar)
                    IconButton(
                      icon: const Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: AppColors.roxo,
                      ),
                      tooltip: 'Editar biografia',
                      onPressed: _editarBiografia,
                    ),
                ],
              ),
              const Divider(height: 24, color: AppColors.borda),
              Text(
                _biografiaAtual,
                style: const TextStyle(
                  color: AppColors.roxo,
                  fontSize: 14,
                  height: 1.6,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (_historicoPendente.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildHistoricoPendente(),
        ],
        if (_possoProporBiografia && !_souDono) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _proporBiografia,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Propor enriquecimento da biografia'),
          ),
        ],
        if (_souDono &&
            _propostasBiografia.any((p) => p.status == 'pendente')) ...[
          const SizedBox(height: 20),
          _buildPropostasBiografiaPendentes(),
        ],
        if (_souDono &&
            _propostasBiografia.any((p) => p.status == 'aprovada')) ...[
          const SizedBox(height: 20),
          _buildPropostasBiografiaAprovadas(),
        ],
        if (_souDono &&
            _propostasBiografia.any(
              (p) => p.status == 'aprovada' && p.propostaTipo == 'conhecimento',
            )) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _gerandoBiografia ? null : _gerarBiografiaIntegral,
            icon: _gerandoBiografia
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome),
            label: Text(
              _gerandoBiografia
                  ? 'Gerando biografia integral...'
                  : 'Gerar nova biografia integral',
            ),
          ),
        ],
        if (!_souDono &&
            _propostasBiografia.any(
              (p) => p.propostoPor == PessoaRepository.usuarioId,
            )) ...[
          const SizedBox(height: 20),
          _buildMinhasPropostasBiografia(),
        ],
        if (colaboradoresVisiveis.isNotEmpty) ...[
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borda),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.groups_outlined,
                      color: AppColors.dourado,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Colaboradores',
                      style: TextStyle(
                        color: AppColors.roxo,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24, color: AppColors.borda),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: colaboradoresVisiveis.map((col) {
                    return Chip(
                      avatar: const CircleAvatar(
                        backgroundColor: Color(0xFFF0EAF5),
                        child: Icon(
                          Icons.person,
                          size: 12,
                          color: AppColors.roxo,
                        ),
                      ),
                      label: Text(
                        '${col.nome} · ${col.papel.rotulo}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.roxo,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: AppColors.borda),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
        if (sharedPessoas.isNotEmpty) ...[
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borda),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.people_outline,
                      color: AppColors.dourado,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Compartilhado com',
                      style: TextStyle(
                        color: AppColors.roxo,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24, color: AppColors.borda),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: sharedPessoas.map((p) {
                    return Chip(
                      avatar: CircleAvatar(
                        backgroundColor: const Color(0xFFF0EAF5),
                        backgroundImage: p.fotoBytes != null
                            ? MemoryImage(p.fotoBytes!)
                            : null,
                        child: p.fotoBytes == null
                            ? const Icon(
                                Icons.person,
                                size: 12,
                                color: AppColors.roxo,
                              )
                            : null,
                      ),
                      label: Text(
                        () {
                          final rotulo = _relacaoPorPessoaId[p.id] ?? '';
                          return rotulo.isNotEmpty
                              ? '${p.nome} ($rotulo)'
                              : p.nome;
                        }(),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.roxo,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: AppColors.borda),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHistoricoPendente() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Fontes históricas pendentes',
            style: TextStyle(
              color: AppColors.roxo,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Processe uma fonte por vez para transformá-la em conhecimento revisável. Nenhuma fonte é alterada automaticamente.',
            style: TextStyle(color: Color(0xFF6D6575), height: 1.35),
          ),
          const SizedBox(height: 8),
          ..._historicoPendente.map(
            (fonte) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${fonte['titulo'] ?? fonte['source_key'] ?? 'Fonte histórica'}',
              ),
              subtitle: Text('${fonte['content'] ?? ''}'),
              trailing: IconButton(
                tooltip: 'Processar fonte',
                icon: const Icon(Icons.auto_awesome, color: AppColors.roxo),
                onPressed: () => _processarHistoricoPendente(fonte),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── ABA 2: LEMBRANÇAS (Timeline Unificada) ──
  Future<void> _gerenciarAssociacoesMemoria() async {
    if (!_souDono || widget.memorial.id == null) return;

    final memorias = await _service.listarMemorias();
    final atuais = await _service.listarIdsMemoriasDoMemorial(
      widget.memorial.id!,
    );
    if (!mounted) return;

    final selecionadas = atuais.intersection(
      memorias.where((m) => m.id != null).map((m) => m.id!).toSet(),
    );
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Memórias deste Memorial'),
            content: SizedBox(
              width: double.maxFinite,
              child: memorias.isEmpty
                  ? const Text('Você ainda não possui memórias para associar.')
                  : ListView(
                      shrinkWrap: true,
                      children: memorias
                          .where((m) => m.id != null)
                          .map(
                            (m) => CheckboxListTile(
                              value: selecionadas.contains(m.id),
                              title: Text(
                                m.titulo.isEmpty ? 'Sem título' : m.titulo,
                              ),
                              subtitle: Text(
                                m.criadaEm
                                    .toLocal()
                                    .toString()
                                    .split(' ')
                                    .first,
                              ),
                              onChanged: (marcada) {
                                setDialogState(() {
                                  if (marcada == true) {
                                    selecionadas.add(m.id!);
                                  } else {
                                    selecionadas.remove(m.id!);
                                  }
                                });
                              },
                            ),
                          )
                          .toList(),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Salvar'),
              ),
            ],
          );
        },
      ),
    );

    final adicionadas = selecionadas.difference(atuais);
    final removidas = atuais.difference(selecionadas);
    for (final memoriaId in adicionadas) {
      await _service.associarMemoriaAoMemorial(
        memoriaId: memoriaId,
        memorialId: widget.memorial.id!,
      );
    }
    for (final memoriaId in removidas) {
      await _service.desassociarMemoriaDoMemorial(
        memoriaId: memoriaId,
        memorialId: widget.memorial.id!,
      );
    }
    if (mounted && (adicionadas.isNotEmpty || removidas.isNotEmpty)) {
      await _carregarDados();
    }
  }

  Widget _buildAbaLembrancas(List<Contribuicao> aprovadas) {
    if (_carregandoLembrancas) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.roxo),
      );
    }

    final totalItens = _memoriasOficiais.length + aprovadas.length;

    if (totalItens == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.timeline_outlined,
                size: 48,
                color: AppColors.borda,
              ),
              const SizedBox(height: 16),
              const Text(
                'Nenhuma recordação ainda',
                style: TextStyle(
                  color: AppColors.roxo,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Seja o primeiro a enviar uma lembrança ou vincule memórias oficiais a este ente querido.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF7A7280),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              if (_possoContribuir) ...[
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _abrirNovaMemoriaDoMemorial,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.roxo,
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Criar lembrança'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _abrirNovaContribuicao,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.roxo,
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Enviar Contribuição'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Unificar e ordenar cronologicamente por data de criação descrescente
    final listaUnificada = <_ItemTimeline>[];
    for (final m in _memoriasOficiais) {
      listaUnificada.add(
        _ItemTimeline(
          titulo: m.titulo,
          autor: 'Proprietário',
          relacao: widget.memorial.parentesco,
          conteudo: m.contexto,
          fotoUrl: m.fotoUrl,
          criadoEm: m.criadaEm,
          isOficial: true,
        ),
      );
    }
    for (final c in aprovadas) {
      listaUnificada.add(
        _ItemTimeline(
          titulo: 'Homenagem',
          autor: c.usuarioContribuidorNome,
          relacao: '',
          conteudo: c.texto ?? '',
          fotoUrl: c.tipoContribuicao == 'foto' ? c.arquivoUrl : null,
          videoUrl: c.tipoContribuicao == 'video' ? c.arquivoUrl : null,
          criadoEm: c.createdAt,
          isOficial: false,
        ),
      );
    }

    listaUnificada.sort((a, b) => b.criadoEm.compareTo(a.criadoEm));

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: _possoContribuir
          ? FloatingActionButton.extended(
              onPressed: _abrirNovaContribuicao,
              backgroundColor: AppColors.roxo,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_comment_outlined, size: 18),
              label: const Text(
                'Contribuir',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            )
          : null,
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 80),
        itemCount: listaUnificada.length + 1 + (_souDono ? 1 : 0),
        itemBuilder: (context, index) {
          if (_souDono && index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: OutlinedButton.icon(
                onPressed: _gerenciarAssociacoesMemoria,
                icon: const Icon(Icons.link),
                label: const Text('Associar memórias existentes'),
              ),
            );
          }
          final offset = _souDono ? 1 : 0;
          if (index == offset) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: OutlinedButton.icon(
                onPressed: _abrirNovaMemoriaDoMemorial,
                icon: const Icon(Icons.add),
                label: const Text('Criar lembrança'),
              ),
            );
          }
          final item = listaUnificada[index - offset - 1];
          return _buildCardTimeline(item);
        },
      ),
    );
  }

  Widget _buildCardTimeline(_ItemTimeline item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header com Autor
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: item.isOficial
                      ? const Color(0xFFF0EAF5)
                      : const Color(0xFFEAF5EF),
                  radius: 18,
                  child: Icon(
                    item.isOficial ? Icons.star_border : Icons.people_outline,
                    color: item.isOficial
                        ? AppColors.roxo
                        : AppColors.verdeApoio,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            item.autor,
                            style: const TextStyle(
                              color: AppColors.roxo,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (item.isOficial) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x1AD4A84F),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Oficial',
                                style: TextStyle(
                                  color: AppColors.dourado,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (item.relacao.isNotEmpty)
                        Text(
                          item.relacao,
                          style: const TextStyle(
                            color: Color(0xFF9B949D),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  _formatarData(item.criadoEm),
                  style: const TextStyle(
                    color: Color(0xFF9B949D),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),

          // Foto anexada (se houver)
          if (item.fotoUrl != null && item.fotoUrl!.isNotEmpty) ...[
            RemoteFoto.card(url: item.fotoUrl!, height: 200),
            const SizedBox(height: 12),
          ],

          // Conteúdo
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.isOficial) ...[
                  Text(
                    item.titulo,
                    style: const TextStyle(
                      color: AppColors.roxo,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  item.conteudo,
                  style: const TextStyle(
                    color: AppColors.roxo,
                    fontSize: 13,
                    height: 1.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── ABA 3: MODERAÇÃO DE CONTRIBUIÇÕES ──
  Widget _buildAbaModeracao() {
    if (!_souDono) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline, size: 48, color: AppColors.borda),
              SizedBox(height: 16),
              Text(
                'Apenas o dono pode moderar contribuições.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.roxo,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final pendentes = _contribuicoes.where((c) => c.pendente).toList();

    if (pendentes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 48,
                color: AppColors.verdeApoio,
              ),
              const SizedBox(height: 16),
              Text(
                'Tudo sob controle',
                style: TextStyle(
                  color: AppColors.roxo,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Não há nenhuma contribuição pendente de aprovação no momento.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF7A7280), fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: pendentes.length,
      itemBuilder: (context, index) {
        final c = pendentes[index];
        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borda),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.usuarioContribuidorNome,
                          style: const TextStyle(
                            color: AppColors.roxo,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          c.usuarioContribuidorEmail,
                          style: const TextStyle(
                            color: AppColors.dourado,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    _formatarData(c.createdAt),
                    style: const TextStyle(
                      color: Color(0xFF9B949D),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const Divider(height: 20),
              if (c.tipoContribuicao == 'foto' &&
                  c.arquivoUrl != null &&
                  c.arquivoUrl!.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: RemoteFoto.card(url: c.arquivoUrl!, height: 150),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                c.texto ?? '',
                style: const TextStyle(
                  color: AppColors.roxo,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              // Theme global: minimumSize Size.fromHeight(54) = largura
              // infinita; override finito evita Aprovar sumir no overflow.
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _moderar(c, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        side: const BorderSide(color: Colors.redAccent),
                        minimumSize: const Size(0, 40),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.close, size: 16),
                      label: const Text('Rejeitar'),
                    ),
                    FilledButton.icon(
                      onPressed: () => _moderar(c, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.verdeApoio,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 40),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Aprovar'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── ABA 4: CURADOR DE IA ──
  Widget _buildAbaCuradorIA() {
    if (_carregandoConversa) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.roxo),
      );
    }

    return Column(
      children: [
        // Chat List
        Expanded(
          child: ListView.builder(
            controller: _chatScrollController,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            itemCount: _conversaUi.length,
            itemBuilder: (context, index) {
              final msg = _conversaUi[index];
              final isMe = msg['role'] == 'user';
              final autor = msg['usuario_nome']?.trim();

              return Align(
                alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: isMe ? AppColors.roxo : Colors.white,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(16),
                      topRight: const Radius.circular(16),
                      bottomLeft: isMe
                          ? const Radius.circular(16)
                          : Radius.zero,
                      bottomRight: isMe
                          ? Radius.zero
                          : const Radius.circular(16),
                    ),
                    border: isMe ? null : Border.all(color: AppColors.borda),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.01),
                        blurRadius: 5,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (msg['historico_origem'] != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            msg['historico_origem'] == 'legado'
                                ? 'Histórico legado'
                                : 'Sessão moderna',
                            style: TextStyle(
                              color: isMe
                                  ? Colors.white.withOpacity(0.65)
                                  : const Color(0xFF8A8192),
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (isMe && autor != null && autor.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            autor,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.75),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      Text(
                        msg['content']!,
                        style: TextStyle(
                          color: isMe ? Colors.white : AppColors.roxo,
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        if (_enviandoChat) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                color: AppColors.roxo,
                strokeWidth: 2,
              ),
            ),
          ),
        ],

        // Input Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.borda)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.fundo,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: TextField(
                    controller: _chatController,
                    style: const TextStyle(fontSize: 14, color: AppColors.roxo),
                    onSubmitted: (_) => _enviarMensagemChat(),
                    decoration: const InputDecoration(
                      hintText: 'Pergunte algo sobre seu legado...',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      border: InputBorder.none,
                      filled: false,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                backgroundColor: AppColors.roxo,
                child: IconButton(
                  icon: const Icon(Icons.send, color: Colors.white, size: 18),
                  onPressed: _enviarMensagemChat,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// Classe Auxiliar para Timeline unificada
class _ItemTimeline {
  const _ItemTimeline({
    required this.titulo,
    required this.autor,
    required this.relacao,
    required this.conteudo,
    this.fotoUrl,
    this.videoUrl,
    required this.criadoEm,
    required this.isOficial,
  });

  final String titulo;
  final String autor;
  final String relacao;
  final String conteudo;
  final String? fotoUrl;
  final String? videoUrl;
  final DateTime criadoEm;
  final bool isOficial;
}

// ── TELA PARA ENVIAR NOVA CONTRIBUIÇÃO ──
class _NovaContribuicaoScreen extends StatefulWidget {
  const _NovaContribuicaoScreen({
    required this.memorialId,
    required this.usuarioDonoId,
    super.key,
  });

  final int memorialId;
  final int usuarioDonoId;

  @override
  State<_NovaContribuicaoScreen> createState() =>
      _NovaContribuicaoScreenState();
}

class _NovaContribuicaoScreenState extends State<_NovaContribuicaoScreen> {
  final _formKey = GlobalKey<FormState>();
  final _conteudoController = TextEditingController();
  final _picker = ImagePicker();

  Uint8List? _fotoBytes;
  bool _enviando = false;
  String _meuNome = '';

  @override
  void initState() {
    super.initState();
    _carregarIdentidade();
  }

  // A contribuição agora é sempre atribuída à conta real logada (não mais a
  // um nome/relação digitados livremente) — corrige a falta de
  // rastreabilidade do fluxo antigo e alinha com o schema real de produção.
  Future<void> _carregarIdentidade() async {
    final dados = await PessoaRepository.obterUsuario();
    if (mounted && dados != null) {
      setState(() {
        _meuNome = '${dados['nome'] ?? ''} ${dados['sobrenome'] ?? ''}'.trim();
      });
    }
  }

  @override
  void dispose() {
    _conteudoController.dispose();
    super.dispose();
  }

  Future<void> _capturarFoto() async {
    try {
      final imagem = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1024,
      );
      if (imagem == null) return;
      final bytes = await imagem.readAsBytes();
      setState(() {
        _fotoBytes = bytes;
      });
    } catch (_) {}
  }

  Future<void> _submeter() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _enviando = true);
    try {
      final contribuicao = Contribuicao(
        memorialId: widget.memorialId,
        tipoConteudo: 'memorial',
        conteudoId: widget.memorialId,
        usuarioDonoId: widget.usuarioDonoId,
        usuarioContribuidorEmail: PessoaRepository.usuarioEmail ?? '',
        usuarioContribuidorNome: _meuNome.isNotEmpty ? _meuNome : 'Familiar',
        tipoContribuicao: _fotoBytes != null ? 'foto' : 'texto',
        texto: _conteudoController.text.trim(),
        fotoBytes: _fotoBytes,
        status: 'pendente',
        createdAt: DateTime.now(),
      );

      await SupabaseService.instance.salvarContribuicao(contribuicao);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Sua lembrança foi enviada para moderação e aparecerá após a aprovação do proprietário!',
            ),
            duration: Duration(seconds: 4),
          ),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _enviando = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao enviar contribuição: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.fundo,
      appBar: AppBar(
        title: const Text(
          'Nova Homenagem',
          style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.bold),
        ),
        backgroundColor: AppColors.fundo,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppColors.roxo),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: _enviando
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.roxo),
                  )
                : Form(
                    key: _formKey,
                    child: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        const Text(
                          'Envie uma Recordação',
                          style: TextStyle(
                            color: AppColors.roxo,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Compartilhe uma história, foto ou mensagem de carinho para fazer parte deste espaço de homenagem.',
                          style: TextStyle(
                            color: Color(0xFF7A7280),
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _meuNome.isNotEmpty
                              ? 'Enviando como $_meuNome (${PessoaRepository.usuarioEmail ?? ''})'
                              : 'Carregando sua identidade...',
                          style: const TextStyle(
                            color: AppColors.dourado,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 24),

                        TextFormField(
                          controller: _conteudoController,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Sua História ou Mensagem',
                            hintText:
                                'Escreva com carinho aquela lembrança inesquecível...',
                            alignLabelWithHint: true,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Por favor, escreva sua história.'
                              : null,
                        ),
                        const SizedBox(height: 20),

                        // Anexo de Foto
                        const Text(
                          'Anexar uma Imagem (Opcional):',
                          style: TextStyle(
                            color: AppColors.roxo,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: _capturarFoto,
                          child: Container(
                            height: 150,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.borda),
                            ),
                            child: _fotoBytes != null
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.memory(
                                      _fotoBytes!,
                                      fit: BoxFit.cover,
                                      alignment: Alignment.topCenter,
                                      width: double.infinity,
                                    ),
                                  )
                                : const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.add_photo_alternate_outlined,
                                        color: AppColors.dourado,
                                        size: 40,
                                      ),
                                      SizedBox(height: 8),
                                      Text(
                                        'Selecionar Foto da Galeria',
                                        style: TextStyle(
                                          color: AppColors.roxo,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        const SizedBox(height: 32),

                        FilledButton(
                          onPressed: _submeter,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.roxo,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(54),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Enviar para Moderação',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

// ── SHEET: GERENCIAR COLABORADORES REAIS (papel editor/colaborador/leitor) ──
class _GerenciarColaboradoresSheet extends StatefulWidget {
  const _GerenciarColaboradoresSheet({
    required this.tipoConteudo,
    required this.conteudoId,
    required this.colaboradoresAtuais,
  });

  final String tipoConteudo;
  final int conteudoId;
  final List<Colaborador> colaboradoresAtuais;

  @override
  State<_GerenciarColaboradoresSheet> createState() =>
      _GerenciarColaboradoresSheetState();
}

class _GerenciarColaboradoresSheetState
    extends State<_GerenciarColaboradoresSheet> {
  List<VinculoFamiliar> _familiares = [];
  final Map<int, PapelColaborador?> _papeis = {};
  final _emailConviteController = TextEditingController();
  PapelColaborador _papelConvite = PapelColaborador.colaborador;
  bool _carregando = true;
  bool _salvando = false;
  bool _enviandoConvite = false;
  bool _alterou = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _emailConviteController.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final familiares = await PessoaRepository.listarVinculosFamiliares();
    if (mounted) {
      setState(() {
        _familiares = familiares;
        for (final f in familiares) {
          final atual = widget.colaboradoresAtuais.firstWhere(
            (c) => c.usuarioId == f.usuarioId,
            orElse: () => Colaborador(
              usuarioId: f.usuarioId,
              nome: f.nome,
              papel: PapelColaborador.leitor,
            ),
          );
          final jaTinhaPermissao = widget.colaboradoresAtuais.any(
            (c) => c.usuarioId == f.usuarioId,
          );
          _papeis[f.usuarioId] = jaTinhaPermissao ? atual.papel : null;
        }
        _carregando = false;
      });
    }
  }

  Future<void> _salvar() async {
    setState(() => _salvando = true);
    try {
      for (final f in _familiares) {
        final papel = _papeis[f.usuarioId];
        final jaTinhaPermissao = widget.colaboradoresAtuais.any(
          (c) => c.usuarioId == f.usuarioId,
        );

        if (papel == null && jaTinhaPermissao) {
          await PessoaRepository.removerPermissaoConteudo(
            tipoConteudo: widget.tipoConteudo,
            conteudoId: widget.conteudoId,
            usuarioIdColaborador: f.usuarioId,
          );
          _alterou = true;
        } else if (papel != null) {
          await PessoaRepository.concederPermissaoConteudo(
            tipoConteudo: widget.tipoConteudo,
            conteudoId: widget.conteudoId,
            usuarioIdColaborador: f.usuarioId,
            papel: papel,
          );
          _alterou = true;
        }
      }
      if (mounted) Navigator.of(context).pop(_alterou);
    } catch (e) {
      if (mounted) {
        setState(() => _salvando = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao salvar permissões: $e')),
        );
      }
    }
  }

  Future<void> _enviarConvite() async {
    final email = _emailConviteController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Informe um e-mail válido.')),
      );
      return;
    }
    setState(() => _enviandoConvite = true);
    try {
      await PessoaRepository.enviarConviteFamiliar(
        email: email,
        tipoConteudoAlvo: widget.tipoConteudo,
        conteudoIdAlvo: widget.conteudoId,
        papelSugerido: _papelConvite,
      );
      if (mounted) {
        _emailConviteController.clear();
        setState(() => _enviandoConvite = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Convite enviado! Quando aceito, o papel escolhido será concedido automaticamente.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _enviandoConvite = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao enviar convite: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borda,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Text(
                  'Gerenciar Colaboradores',
                  style: TextStyle(
                    color: AppColors.roxo,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Expanded(
                child: _carregando
                    ? const Center(
                        child: CircularProgressIndicator(color: AppColors.roxo),
                      )
                    : ListView(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                        children: [
                          if (_familiares.isEmpty)
                            const Text(
                              'Você ainda não tem familiares vinculados. Convide alguém pelo e-mail abaixo.',
                              style: TextStyle(
                                color: Color(0xFF7A7280),
                                fontSize: 13,
                                height: 1.4,
                              ),
                            )
                          else
                            ..._familiares.map((f) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        f.nome,
                                        style: const TextStyle(
                                          color: AppColors.roxo,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    DropdownButton<PapelColaborador?>(
                                      value: _papeis[f.usuarioId],
                                      hint: const Text(
                                        'Nenhum acesso',
                                        style: TextStyle(fontSize: 13),
                                      ),
                                      items: [
                                        const DropdownMenuItem<
                                          PapelColaborador?
                                        >(
                                          value: null,
                                          child: Text('Nenhum acesso'),
                                        ),
                                        ...PapelColaborador.values.map(
                                          (p) =>
                                              DropdownMenuItem<
                                                PapelColaborador?
                                              >(
                                                value: p,
                                                child: Text(p.rotulo),
                                              ),
                                        ),
                                      ],
                                      onChanged: (valor) {
                                        setState(
                                          () => _papeis[f.usuarioId] = valor,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              );
                            }),
                          const Divider(height: 32),
                          const Text(
                            'Convidar por e-mail',
                            style: TextStyle(
                              color: AppColors.roxo,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _emailConviteController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              hintText: 'email@exemplo.com',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButton<PapelColaborador>(
                            value: _papelConvite,
                            isExpanded: true,
                            items: PapelColaborador.values
                                .map(
                                  (p) => DropdownMenuItem(
                                    value: p,
                                    child: Text('${p.rotulo} — ${p.descricao}'),
                                  ),
                                )
                                .toList(),
                            onChanged: (valor) {
                              if (valor != null)
                                setState(() => _papelConvite = valor);
                            },
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _enviandoConvite ? null : _enviarConvite,
                            icon: _enviandoConvite
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.mail_outline, size: 16),
                            label: const Text('Enviar convite'),
                          ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: FilledButton(
                  onPressed: _salvando ? null : _salvar,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.roxo,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: _salvando
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Salvar permissões'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
