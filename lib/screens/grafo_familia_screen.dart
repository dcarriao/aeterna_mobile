import 'package:flutter/material.dart';

import '../models/pessoa.dart';
import '../models/memorial.dart';
import '../services/pessoa_relacionamento_service.dart';
import '../theme/app_theme.dart';
import '../services/supabase_service.dart';
import '../widgets/pessoa_avatar.dart';
import 'memorial_detalhe_screen.dart';
import 'memoria_detalhe_screen.dart';
import 'pessoa_detalhe_screen.dart';

/// Sprint L — Mapa da Família (esqueleto).
///
/// Mostra a estrutura familiar do usuário como uma árvore simples
/// (Darlan → [Alice (esposa), Bia (filha), Douglas (irmão), José (pai)]
/// → netos, primos, etc.).
///
/// É a base para futuras evoluções (grafo interativo, navegação
/// por fase da vida, etc.).
class GrafoFamiliaScreen extends StatefulWidget {
  const GrafoFamiliaScreen({
    this.onAbrirMemoria,
    this.titulosMemorias = const {},
    super.key,
  });

  final void Function(int memoriaId)? onAbrirMemoria;
  final Map<int, String> titulosMemorias;

  @override
  State<GrafoFamiliaScreen> createState() => _GrafoFamiliaScreenState();
}

class _GrafoFamiliaScreenState extends State<GrafoFamiliaScreen> {
  List<Map<String, dynamic>> _grafo = const [];
  List<Map<String, dynamic>> _mapaPessoas = const [];
  List<Map<String, dynamic>> _mapaRelacionamentos = const [];
  List<Map<String, dynamic>> _mapaParentalidade = const [];
  int _pessoaReferenciaId = 0;
  int _profundidadeMapa = 2;
  bool _podeExpandirMapa = false;

  /// S.9.3.2 — pets dos quais o usuário logado é tutor (seção separada,
  /// nunca nas gerações humanas).
  List<Pessoa> _meusPets = const [];

  /// S.9.4d — pessoa_id → memorial_id (fita preta no mapa; toque abre
  /// o memorial).
  Map<int, int> _memorialPorPessoa = const {};

  /// S.9.4c — memoriais que têm parentesco mas cuja pessoa NÃO está na
  /// árvore de relacionamentos (ex.: Douglas, "Irmão"). Entram no mapa
  /// automaticamente, posicionados pela geração do parentesco.
  List<Memorial> _memoriaisOrfaos = const [];

  /// pessoa_id (falecido) → foto do memorial, fallback se pessoas.foto vazia.
  bool _carregando = true;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final sw = Stopwatch()..start();
    print('[PERF] tela=MapaFamilia inicio=${DateTime.now().toIso8601String()}');
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      // S.9.3.1 (Item 9) — queries independentes paralelizadas.
      final resultados = await Future.wait<dynamic>([
        PessoaRepository.listar(),
        PessoaRelacionamentoService.instance.obterMapaFamiliarExpansao(
          pessoaReferenciaId: PessoaRepository.usuarioId,
          direcao: 'ambas',
          profundidade: _profundidadeMapa,
        ),
        SupabaseService.instance.listarMemoriais(),
        SupabaseService.instance.listarMemoriaisColaborativos(),
        SupabaseService.instance.listarMemorialIdsDePets(),
      ]);
      final pessoas = resultados[0] as List<Pessoa>;
      final mapaV2 = resultados[1] as Map<String, dynamic>?;
      final grafo = _grafoDoMapaV2(mapaV2);
      final memoriaisProprios = resultados[2] as List<Memorial>;
      final memoriaisColab = resultados[3] as List<Memorial>;
      final petMemorialIds = resultados[4] as Set<int>;
      // Propios + colaborativos (foto do memorial acessivel a quem ja ve).
      final memoriais = <Memorial>[...memoriaisProprios, ...memoriaisColab];
      // S.9.3.2 — Meus Pets: pets relacionados ao usuário logado
      // (tutoria; um pet com dois tutores aparece uma vez em cada mapa,
      // sem duplicar o registro em pessoas).
      final rels = await PessoaRelacionamentoService.instance.listarContatos(
        pessoaId: PessoaRepository.usuarioId,
      );
      final idsRelacionados = {for (final r in rels) r['pessoa_b_id'] as int};
      // S.9.4c — pet falecido com memorial vive no memorial (regra igual
      // à da lista Pets).
      final memorialPorPessoa = await PessoaRepository.mapaPessoaMemorial();
      final comMemorial = memorialPorPessoa.keys.toSet();
      final falecidoIds = {
        for (final p in pessoas)
          if (p.falecido) p.id,
      };
      final meusPets =
          pessoas
              .where(
                (p) =>
                    p.isPet &&
                    idsRelacionados.contains(p.id) &&
                    !(p.falecido && comMemorial.contains(p.id)),
              )
              .toList()
            ..sort((a, b) => a.nome.compareTo(b.nome));

      // S.9.4c — memoriais órfãos: têm parentesco mas a pessoa não está
      // na árvore. Removemos os que já aparecem na árvore (por memorial_id
      // ou por nome) e os de pets, para não duplicar.
      final idsNaArvore = grafo
          .map<int>((r) => (r['pessoa_b_id'] as num).toInt())
          .toSet();
      final memoriaisNaArvore = <int>{
        for (final bId in idsNaArvore)
          if (falecidoIds.contains(bId) && memorialPorPessoa[bId] != null)
            memorialPorPessoa[bId]!,
      };
      final nomesNaArvore = grafo
          .map((r) => ((r['nome'] as String?) ?? '').toLowerCase().trim())
          .toSet();
      final orfaos = memoriais
          .where(
            (m) =>
                m.id != null &&
                !petMemorialIds.contains(m.id) &&
                !memoriaisNaArvore.contains(m.id) &&
                !nomesNaArvore.contains(m.nome.toLowerCase().trim()),
          )
          .toList();

      if (mounted) {
        setState(() {
          _grafo = grafo;
          _mapaPessoas = _mapas(mapaV2?['pessoas']);
          _mapaRelacionamentos = _mapas(mapaV2?['relacionamentos']);
          _mapaParentalidade = _mapas(mapaV2?['parentalidade_normalizada']);
          _pessoaReferenciaId =
              (mapaV2?['pessoa_referencia_id'] as num?)?.toInt() ??
              PessoaRepository.usuarioId;
          final expansao = mapaV2?['expansao'];
          _podeExpandirMapa =
              expansao is Map &&
              (expansao['pode_expandir_ascendentes'] == true ||
                  expansao['pode_expandir_descendentes'] == true);
          _meusPets = meusPets;
          _memorialPorPessoa = memorialPorPessoa;
          _memoriaisOrfaos = orfaos;
          _carregando = false;
        });
      }
      print('[PERF] tela=MapaFamilia pronta_em_ms=${sw.elapsedMilliseconds}');
    } catch (e) {
      print('[GrafoFamilia] _carregar ERRO: $e');
      if (mounted) {
        setState(() {
          _carregando = false;
          _erro = 'Não foi possível carregar o Mapa da Família.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.fundo,
      appBar: AppBar(
        title: const Text(
          'Mapa da Família',
          style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w800),
        ),
        backgroundColor: AppColors.fundo,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppColors.roxo),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: _carregando
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.roxo),
                  )
                : _erro != null
                ? _buildErro()
                : (_grafo.isEmpty && _memoriaisOrfaos.isEmpty)
                ? _vazio()
                : RefreshIndicator(
                    onRefresh: _carregar,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                      children: [
                        _buildFamilyDiagram(),
                        if (_memoriaisOrfaos.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.only(top: 24, bottom: 12),
                            child: Text(
                              'Memoriais sem conexão na árvore',
                              style: TextStyle(
                                color: AppColors.roxo,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          ..._memoriaisOrfaos.map(_buildCardMemorialOrfao),
                        ],
                        ..._buildMeusPets(),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// S.9.3.2 — "Meu Pet"/"Meus Pets": abaixo da árvore, fora das gerações.
  List<Widget> _buildMeusPets() {
    if (_meusPets.isEmpty) return const [];
    return [
      const SizedBox(height: 28),
      Row(
        children: [
          const Icon(Icons.pets, color: AppColors.dourado, size: 20),
          const SizedBox(width: 8),
          Text(
            _meusPets.length == 1 ? 'Meu Pet' : 'Meus Pets',
            style: const TextStyle(
              color: AppColors.roxo,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      ..._meusPets.map(
        (pet) => Container(
          margin: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PessoaDetalheScreen(
                    pessoa: pet,
                    onAbrirMemoria: (id) {
                      final cb = widget.onAbrirMemoria;
                      if (cb != null) {
                        cb(id);
                      } else {
                        _abrirMemoriaFallback(id);
                      }
                    },
                    titulosMemorias: widget.titulosMemorias,
                  ),
                ),
              ),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borda),
                ),
                child: Row(
                  children: [
                    PessoaAvatar(
                      radius: 20,
                      fotoUrl: pet.fotoUrl,
                      fotoBytes: pet.fotoBytes,
                      falecido: pet.falecido,
                      isPet: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pet.nome,
                            style: const TextStyle(
                              color: AppColors.roxo,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (pet.especieRacaLabel != null)
                            Text(
                              pet.especieRacaLabel!,
                              style: const TextStyle(
                                color: Color(0xFF7A7280),
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: Colors.grey.shade400),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  /// S.9.4d — abre o memorial da pessoa (fita preta).
  Future<void> _abrirMemorialDe(Pessoa pessoa) async {
    final memorialId = _memorialPorPessoa[pessoa.id];
    if (memorialId == null) return;
    // Nao filtrar por dono: colaboradores / familia veem o mesmo memorial.
    final m = await SupabaseService.instance.obterMemorialPorId(memorialId);
    if (m == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MemorialDetalheScreen(memorial: m)),
    );
  }

  Widget _buildErro() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.cloud_off, size: 56, color: AppColors.dourado),
          const SizedBox(height: 16),
          Text(
            _erro!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.roxo,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _carregar,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Tentar novamente'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.roxo,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _vazio() {
    return const Padding(
      padding: EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.diversity_3, size: 56, color: AppColors.dourado),
          SizedBox(height: 16),
          Text(
            'O Mapa da Família começa com a primeira relação.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.roxo,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Abra qualquer pessoa e conecte-a a quem vive junto com ela. '
            'O grafo familiar vai crescer organicamente a partir daí.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF7A7280),
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _mapas(dynamic value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Widget _buildFamilyDiagram() {
    if (_mapaPessoas.isEmpty) return const SizedBox.shrink();
    final nodes = <_FamilyDiagramNode>[];
    for (final raw in _mapaPessoas) {
      final id = (raw['id'] as num?)?.toInt();
      if (id == null || raw['tipo'] == 'pet') continue;
      final pessoa = Pessoa.fromMap(raw);
      nodes.add(
        _FamilyDiagramNode(
          id: id,
          pessoa: pessoa,
          generation: (((raw['geracao'] as num?)?.toInt() ?? 0).clamp(
            -2,
            2,
          )).toInt(),
        ),
      );
    }
    if (nodes.isEmpty) return const SizedBox.shrink();
    return _FamilyDiagram(
      nodes: nodes,
      relationships: _mapaRelacionamentos,
      parentalidade: _mapaParentalidade,
      referenciaId: _pessoaReferenciaId,
      onOpenPessoa: (pessoa) {
        if (_memorialPorPessoa.containsKey(pessoa.id) && pessoa.falecido) {
          _abrirMemorialDe(pessoa);
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PessoaDetalheScreen(
              pessoa: pessoa,
              onAbrirMemoria: (id) {
                final callback = widget.onAbrirMemoria;
                if (callback != null) {
                  callback(id);
                } else {
                  _abrirMemoriaFallback(id);
                }
              },
              titulosMemorias: widget.titulosMemorias,
            ),
          ),
        );
      },
      onExpand: _podeExpandirMapa
          ? () async {
              if (!mounted) return;
              setState(
                () => _profundidadeMapa = (_profundidadeMapa + 2)
                    .clamp(2, 6)
                    .toInt(),
              );
              await _carregar();
            }
          : null,
    );
  }

  List<Map<String, dynamic>> _grafoDoMapaV2(Map<String, dynamic>? mapa) {
    if (mapa == null || mapa['version'] != 2) return const [];
    final pessoas = <int, Map<String, dynamic>>{
      for (final raw in (mapa['pessoas'] as List? ?? const []))
        if (raw is Map && raw['id'] is num)
          (raw['id'] as num).toInt(): Map<String, dynamic>.from(raw),
    };
    final rows = <Map<String, dynamic>>[];
    for (final raw in (mapa['relacionamentos'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final a = (raw['pessoa_a_id'] as num?)?.toInt();
      final b = (raw['pessoa_b_id'] as num?)?.toInt();
      if (a == null || b == null || a == b) {
        continue;
      }
      for (final endpoint in [a, b]) {
        final pessoa = pessoas[endpoint];
        if (pessoa == null || pessoa['tipo'] == 'pet') continue;
        final geracao = (pessoa['geracao'] as num?)?.toInt() ?? 99;
        rows.add({
          'pessoa_b_id': endpoint,
          'nome': '${pessoa['nome'] ?? ''} ${pessoa['sobrenome'] ?? ''}'.trim(),
          'relacao_b_para_a': endpoint == a
              ? raw['relacao_a_para_b'] ?? raw['tipo'] ?? ''
              : raw['relacao_b_para_a'] ?? raw['tipo'] ?? '',
          'nivel': geracao.abs(),
        });
      }
    }
    final seen = <String>{};
    return rows.where((row) {
      final key = '${row['pessoa_b_id']}';
      return seen.add(key);
    }).toList();
  }

  /// S.9.4c — card de um memorial órfão no mapa: fita preta, rótulo do
  /// parentesco e toque abre o memorial diretamente.
  Widget _buildCardMemorialOrfao(Memorial m) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => MemorialDetalheScreen(memorial: m),
            ),
          ),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.borda),
            ),
            child: Row(
              children: [
                PessoaAvatar(radius: 16, fotoUrl: m.fotoUrl, falecido: true),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.nome,
                        style: const TextStyle(
                          color: AppColors.roxo,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (m.parentesco.trim().isNotEmpty)
                        Text(
                          m.parentesco,
                          style: const TextStyle(
                            color: Color(0xFF7A7280),
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  color: Color(0xFF9B949D),
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _abrirMemoriaFallback(int memoriaId) async {
    final m = await PessoaRepository.obterMemoriaPorId(memoriaId);
    if (!mounted) return;
    if (m == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir esta memória.')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MemoriaDetalheScreen(
          memoria: m,
          somenteLeitura: m.isRecebidaDeOutraConta,
        ),
      ),
    );
  }
}

class _FamilyDiagramNode {
  const _FamilyDiagramNode({
    required this.id,
    required this.pessoa,
    required this.generation,
  });

  final int id;
  final Pessoa pessoa;
  final int generation;
}

class _FamilyDiagram extends StatelessWidget {
  const _FamilyDiagram({
    required this.nodes,
    required this.relationships,
    required this.parentalidade,
    required this.referenciaId,
    required this.onOpenPessoa,
    this.onExpand,
  });

  static const _nodeWidth = 178.0;
  static const _nodeHeight = 108.0;
  static const _horizontalGap = 18.0;
  static const _verticalGap = 76.0;

  final List<_FamilyDiagramNode> nodes;
  final List<Map<String, dynamic>> relationships;
  final List<Map<String, dynamic>> parentalidade;
  final int referenciaId;
  final void Function(Pessoa pessoa) onOpenPessoa;
  final Future<void> Function()? onExpand;

  @override
  Widget build(BuildContext context) {
    final byGeneration = <int, List<_FamilyDiagramNode>>{};
    for (final node in nodes) {
      byGeneration.putIfAbsent(node.generation, () => []).add(node);
    }
    final generations = byGeneration.keys.toList()..sort();
    final inconsistencias = parentalidade
        .where((edge) => edge['estado_normalizacao'] != 'consistente')
        .length;
    final maxNodes = byGeneration.values.fold<int>(0, (max, row) {
      return row.length > max ? row.length : max;
    });
    final contentWidth =
        (maxNodes * _nodeWidth) +
        ((maxNodes - 1).clamp(0, 1000) * _horizontalGap) +
        32;
    final contentHeight =
        generations.length * _nodeHeight +
        ((generations.length - 1).clamp(0, 1000) * _verticalGap) +
        32;
    final positions = <int, Offset>{};
    for (var row = 0; row < generations.length; row++) {
      final generation = generations[row];
      final generationNodes = byGeneration[generation]!
        ..sort((a, b) {
          if (a.id == referenciaId) return -1;
          if (b.id == referenciaId) return 1;
          return a.pessoa.nome.compareTo(b.pessoa.nome);
        });
      final rowWidth =
          generationNodes.length * _nodeWidth +
          (generationNodes.length - 1) * _horizontalGap;
      final left = (contentWidth - rowWidth) / 2;
      for (var index = 0; index < generationNodes.length; index++) {
        positions[generationNodes[index].id] = Offset(
          left + index * (_nodeWidth + _horizontalGap),
          16 + row * (_nodeHeight + _verticalGap),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.account_tree, color: AppColors.dourado, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Mapa genealógico',
                style: TextStyle(
                  color: AppColors.roxo,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              'Arraste e aproxime',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          children: const [
            _DiagramLegend(color: AppColors.roxo, label: 'Parentalidade'),
            _DiagramLegend(color: AppColors.dourado, label: 'Afinidade'),
            _DiagramLegend(color: Color(0xFF9B5C87), label: 'Conjugalidade'),
          ],
        ),
        if (inconsistencias > 0) ...[
          const SizedBox(height: 8),
          Text(
            '$inconsistencias vínculo(s) precisam de regularização dos dados. '
            'O mapa preserva a evidência, mas não corrige registros.',
            style: const TextStyle(
              color: Color(0xFF7A4E00),
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(
          height: 480,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Color(0xFFF8F4FA)),
              child: InteractiveViewer(
                constrained: false,
                boundaryMargin: const EdgeInsets.all(160),
                minScale: 0.55,
                maxScale: 2.2,
                alignment: Alignment.center,
                child: SizedBox(
                  width: contentWidth,
                  height: contentHeight,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _FamilyDiagramPainter(
                            positions: positions,
                            relationships: relationships,
                            parentalidade: parentalidade,
                            nodeSize: const Size(_nodeWidth, _nodeHeight),
                          ),
                        ),
                      ),
                      for (final node in nodes)
                        Positioned(
                          left: positions[node.id]?.dx ?? 0,
                          top: positions[node.id]?.dy ?? 0,
                          width: _nodeWidth,
                          height: _nodeHeight,
                          child: _FamilyPersonCard(
                            node: node,
                            reference: node.id == referenciaId,
                            onTap: () => onOpenPessoa(node.pessoa),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (onExpand != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onExpand,
              icon: const Icon(Icons.unfold_more, size: 18),
              label: const Text('Expandir mapa'),
            ),
          ),
      ],
    );
  }
}

class _FamilyPersonCard extends StatelessWidget {
  const _FamilyPersonCard({
    required this.node,
    required this.reference,
    required this.onTap,
  });

  final _FamilyDiagramNode node;
  final bool reference;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: reference ? 5 : 2,
      shadowColor: reference ? AppColors.dourado : Colors.black12,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: reference ? AppColors.dourado : AppColors.borda,
              width: reference ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              PessoaAvatar(
                radius: 25,
                fotoUrl: node.pessoa.fotoUrl,
                fotoBytes: node.pessoa.fotoBytes,
                falecido: node.pessoa.falecido,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (reference)
                      const Text(
                        'Você',
                        style: TextStyle(
                          color: AppColors.dourado,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    Text(
                      '${node.pessoa.nome} ${node.pessoa.apelido ?? ''}'.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.roxo,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (node.pessoa.falecido)
                      const Text(
                        'In memoriam',
                        style: TextStyle(color: Colors.black87, fontSize: 10),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiagramLegend extends StatelessWidget {
  const _DiagramLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 18, height: 3, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: Color(0xFF6D6575)),
        ),
      ],
    );
  }
}

class _FamilyDiagramPainter extends CustomPainter {
  const _FamilyDiagramPainter({
    required this.positions,
    required this.relationships,
    required this.parentalidade,
    required this.nodeSize,
  });

  final Map<int, Offset> positions;
  final List<Map<String, dynamic>> relationships;
  final List<Map<String, dynamic>> parentalidade;
  final Size nodeSize;

  @override
  void paint(Canvas canvas, Size size) {
    final parentPaint = Paint()
      ..color = AppColors.roxo.withOpacity(0.45)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final affinityPaint = Paint()
      ..color = AppColors.dourado.withOpacity(0.8)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final spousePaint = Paint()
      ..color = const Color(0xFF9B5C87)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    final drawnParents = <String>{};
    for (final edge in parentalidade) {
      if (edge['estado_normalizacao'] != 'consistente') continue;
      final parent = (edge['pessoa_parent_id'] as num?)?.toInt();
      final child = (edge['pessoa_child_id'] as num?)?.toInt();
      final start = positions[parent];
      final end = positions[child];
      if (parent == null || child == null || start == null || end == null) {
        continue;
      }
      final key = '$parent:$child';
      if (!drawnParents.add(key)) continue;
      final affinity = edge['natureza_vinculo'] == 'afinidade';
      final paint = affinity ? affinityPaint : parentPaint;
      final startPoint = Offset(
        start.dx + nodeSize.width / 2,
        start.dy + nodeSize.height,
      );
      final endPoint = Offset(end.dx + nodeSize.width / 2, end.dy);
      final middleY = (startPoint.dy + endPoint.dy) / 2;
      final path = Path()
        ..moveTo(startPoint.dx, startPoint.dy)
        ..lineTo(startPoint.dx, middleY)
        ..lineTo(endPoint.dx, middleY)
        ..lineTo(endPoint.dx, endPoint.dy);
      canvas.drawPath(path, paint);
    }

    final drawnSpouses = <String>{};
    for (final relation in relationships) {
      if (relation['tipo'] != 'CONJUGE' && relation['tipo'] != 'COMPANHEIRO') {
        continue;
      }
      final a = (relation['pessoa_a_id'] as num?)?.toInt();
      final b = (relation['pessoa_b_id'] as num?)?.toInt();
      final start = positions[a];
      final end = positions[b];
      if (a == null || b == null || start == null || end == null) continue;
      final key = a < b ? '$a:$b' : '$b:$a';
      if (!drawnSpouses.add(key)) continue;
      final aCenter = Offset(
        start.dx + nodeSize.width / 2,
        start.dy + nodeSize.height / 2,
      );
      final bCenter = Offset(
        end.dx + nodeSize.width / 2,
        end.dy + nodeSize.height / 2,
      );
      canvas.drawLine(aCenter, bCenter, spousePaint);
    }

    // Mesmo quando a RPC não normaliza uma relação como parentalidade, os
    // dois nós continuam conectados visualmente pelo relacionamento formal.
    final drawnRelations = <String>{};
    for (final relation in relationships) {
      if (relation['tipo'] == 'CONJUGE' || relation['tipo'] == 'COMPANHEIRO') {
        continue;
      }
      final a = (relation['pessoa_a_id'] as num?)?.toInt();
      final b = (relation['pessoa_b_id'] as num?)?.toInt();
      final start = positions[a];
      final end = positions[b];
      if (a == null || b == null || start == null || end == null) continue;
      final key = a < b ? '$a:$b' : '$b:$a';
      if (!drawnRelations.add(key)) continue;
      canvas.drawLine(
        Offset(start.dx + nodeSize.width / 2, start.dy + nodeSize.height / 2),
        Offset(end.dx + nodeSize.width / 2, end.dy + nodeSize.height / 2),
        affinityPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FamilyDiagramPainter oldDelegate) {
    return oldDelegate.positions != positions ||
        oldDelegate.relationships != relationships ||
        oldDelegate.parentalidade != parentalidade;
  }
}
