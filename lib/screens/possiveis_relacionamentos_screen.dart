import 'package:flutter/material.dart';

import '../models/genealogical_suggestion.dart';
import '../services/pessoa_relacionamento_service.dart';
import '../theme/app_theme.dart';

class PossiveisRelacionamentosScreen extends StatefulWidget {
  const PossiveisRelacionamentosScreen({
    required this.pessoaReferenciaId,
    super.key,
  });

  final int pessoaReferenciaId;

  @override
  State<PossiveisRelacionamentosScreen> createState() =>
      _PossiveisRelacionamentosScreenState();
}

class _PossiveisRelacionamentosScreenState
    extends State<PossiveisRelacionamentosScreen> {
  final _service = PessoaRelacionamentoService.instance;
  List<GenealogicalSuggestion> _sugestoes = const [];
  final _selecionadas = <int>{};
  bool _carregando = true;
  bool _salvando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final sugestoes = await _service.listarSugestoesGenealogicas(
        pessoaReferenciaId: widget.pessoaReferenciaId,
      );
      if (!mounted) return;
      setState(() {
        _sugestoes = sugestoes;
        _selecionadas.removeWhere(
          (id) => !sugestoes.any((s) => s.id == id),
        );
        _carregando = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _erro = 'Não foi possível carregar as possibilidades.';
          _carregando = false;
        });
      }
    }
  }

  Future<void> _confirmar() async {
    if (_selecionadas.isEmpty || _salvando) return;
    setState(() => _salvando = true);
    try {
      await _service.confirmarSugestoesGenealogicas(_selecionadas.toList());
      if (!mounted) return;
      _selecionadas.clear();
      await _carregar();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Relacionamentos confirmados.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A seleção não pôde ser confirmada. Nada foi alterado.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _descartar(GenealogicalSuggestion sugestao) async {
    try {
      await _service.descartarSugestaoGenealogica(sugestao.id);
      if (mounted) await _carregar();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível descartar a sugestão.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.fundo,
      appBar: AppBar(
        title: const Text('Possíveis relacionamentos'),
        backgroundColor: AppColors.fundo,
        foregroundColor: AppColors.roxo,
        elevation: 0,
      ),
      body: _carregando
          ? const Center(child: CircularProgressIndicator(color: AppColors.roxo))
          : _erro != null
              ? Center(child: Text(_erro!))
              : _sugestoes.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: Text(
                          'Não encontramos possibilidades com base nos relacionamentos confirmados.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      children: [
                        const Text(
                          'Estas são possibilidades calculadas a partir dos vínculos já confirmados. Nada é criado sem sua confirmação.',
                          style: TextStyle(color: Color(0xFF6D6575), height: 1.4),
                        ),
                        const SizedBox(height: 12),
                        ..._sugestoes.map(_buildSugestao),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _selecionadas.isEmpty || _salvando
                              ? null
                              : _confirmar,
                          icon: _salvando
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.check),
                          label: Text(
                            _salvando
                                ? 'Confirmando...'
                                : 'Confirmar selecionados (${_selecionadas.length})',
                          ),
                        ),
                      ],
                    ),
    );
  }

  Widget _buildSugestao(GenealogicalSuggestion sugestao) {
    final nome = sugestao.nomeCandidata ?? 'Pessoa #${sugestao.pessoaCandidataId}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          CheckboxListTile(
            value: _selecionadas.contains(sugestao.id),
            onChanged: (value) => setState(() {
              if (value == true) {
                _selecionadas.add(sugestao.id);
              } else {
                _selecionadas.remove(sugestao.id);
              }
            }),
            title: Text('$nome · ${sugestao.titulo}'),
            subtitle: Text(
              sugestao.natureza == 'dedutivel'
                  ? 'Possibilidade deduzida de vínculos confirmados.'
                  : 'Possibilidade que precisa de confirmação.',
            ),
          ),
          if (sugestao.fundamentacao.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  sugestao.fundamentacao,
                  style: const TextStyle(color: Color(0xFF6D6575)),
                ),
              ),
            ),
          if (sugestao.ambiguidades.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Há uma ambiguidade de ascendência; confirme somente se a alternativa estiver correta.',
                  style: TextStyle(color: AppColors.dourado),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => _descartar(sugestao),
              icon: const Icon(Icons.close, size: 18),
              label: const Text('Descartar'),
            ),
          ),
        ],
      ),
    );
  }
}
