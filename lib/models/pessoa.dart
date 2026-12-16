import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase/supabase.dart';

import 'convite_familiar.dart';
import 'memoria.dart';
import '../services/storage_access_service.dart';

class Pessoa {
  Pessoa({
    required this.nome,
    this.apelido,
    this.parentesco = '',
    this.tipo = 'humano',
    this.especie,
    this.raca,
    this.dataNascimento,
    this.fotoBase64,
    this.email,
    this.telefone,
    this.authUserId,
    this.authId,
    this.criadoPorId,
    this.situacao = 'pendente',
    this.falecido = false,
    DateTime? createdAt,
    int? id,
  }) : id = id ?? DateTime.now().millisecondsSinceEpoch,
       createdAt = createdAt ?? DateTime.now();

  final int id;
  final String nome;
  final String? apelido;
  final String parentesco;
  final String tipo;

  /// S.9.3.1 — Espécie do pet (ex: 'Cachorro', 'Gato'). Sempre null para humanos.
  final String? especie;

  /// S.9.3.1 — Raça do pet (texto livre, opcional). Sempre null para humanos.
  final String? raca;

  final DateTime? dataNascimento;
  final String? fotoBase64;
  final String? email;
  final String? telefone;
  final String? authUserId;
  final String? authId;
  final int? criadoPorId;
  final String situacao;
  final bool falecido;
  final DateTime createdAt;

  Uint8List? get fotoBytes {
    if (fotoBase64 == null || fotoBase64!.isEmpty) return null;
    if (fotoBase64!.startsWith('http')) return null;
    // Caminho de Storage (ex.: usuario_N/...) não é base64.
    if (PessoaRepository._pareceCaminhoStorage(fotoBase64!)) return null;
    try {
      return base64Decode(fotoBase64!);
    } catch (_) {
      return null;
    }
  }

  /// URL pública da foto. Aceita http(s) ou caminho do bucket `fotos`.
  String? get fotoUrl => PessoaRepository.resolverUrlFoto(fotoBase64);

  bool get isPet => tipo == 'pet';
  bool get isHumano => tipo == 'humano';

  /// S.9.3.1 — Rótulo "Gato • Siamês" / "Cachorro" para exibição.
  /// Retorna null se não houver espécie (nunca inventa texto artificial).
  String? get especieRacaLabel {
    if (!isPet) return null;
    final e = especie?.trim() ?? '';
    final r = raca?.trim() ?? '';
    if (e.isEmpty && r.isEmpty) return null;
    if (e.isEmpty) return r;
    if (r.isEmpty) return e;
    return '$e • $r';
  }

  bool get isAutenticavel => isHumano && authUserId != null;

  Pessoa copyWith({String? fotoBase64}) {
    return Pessoa(
      id: id,
      nome: nome,
      apelido: apelido,
      parentesco: parentesco,
      tipo: tipo,
      especie: especie,
      raca: raca,
      dataNascimento: dataNascimento,
      fotoBase64: fotoBase64 ?? this.fotoBase64,
      email: email,
      telefone: telefone,
      authUserId: authUserId,
      authId: authId,
      criadoPorId: criadoPorId,
      situacao: situacao,
      falecido: falecido,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id > 0) 'id': id,
      'nome': nome,
      'sobrenome': apelido,
      'email': email,
      'telefone': telefone,
      'data_nascimento': dataNascimento?.toIso8601String(),
      'foto_perfil': fotoBase64,
      'tipo': tipo,
      if (especie != null) 'especie': especie,
      if (raca != null) 'raca': raca,
      'situacao': situacao,
      'falecido': falecido,
      if (authUserId != null) 'auth_user_id': authUserId,
      if (authId != null) 'auth_id': authId,
      if (criadoPorId != null) 'criado_por_id': criadoPorId,
    };
  }

  factory Pessoa.fromMap(Map<String, dynamic> map) {
    final criadaEm = map['created_at'] != null
        ? DateTime.tryParse('${map['created_at']}')
        : (map['data_criacao'] != null
              ? DateTime.tryParse('${map['data_criacao']}')
              : null);
    return Pessoa(
      id: map['id'] is int
          ? map['id'] as int
          : int.tryParse('${map['id']}') ?? 0,
      nome: (map['nome'] as String?) ?? '',
      apelido: (map['sobrenome'] as String?) ?? (map['apelido'] as String?),
      parentesco: (map['parentesco'] as String?) ?? '',
      tipo: (map['tipo'] as String?) ?? 'humano',
      especie: map['especie'] as String?,
      raca: map['raca'] as String?,
      dataNascimento: map['data_nascimento'] != null
          ? DateTime.tryParse('${map['data_nascimento']}')
          : null,
      fotoBase64:
          (map['foto_perfil'] as String?) ?? (map['fotoBase64'] as String?),
      email: map['email'] as String?,
      telefone: map['telefone'] as String?,
      authUserId: map['auth_user_id'] as String?,
      authId: map['auth_id'] as String?,
      criadoPorId: (map['criado_por_id'] as num?)?.toInt(),
      situacao: (map['situacao'] as String?) ?? 'pendente',
      falecido: map['falecido'] as bool? ?? false,
      createdAt: criadaEm ?? DateTime.now(),
    );
  }
}

class PessoaRepository {
  PessoaRepository._();

  static const _url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://zfpvfljmnlgsqiqdxmka.supabase.co',
  );
  static const _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  // ID de usuário dinâmico para isolamento de dados
  static int usuarioId = 2;

  // ID legado (usuarios.id) para queries que ainda usam a FK antiga
  static int? legadoUsuarioId;

  /// ID funcional para queries: prioriza o legado (usuarios.id),
  /// fallback para o novo (pessoas.id).
  static int get dbUsuarioId => legadoUsuarioId ?? usuarioId;

  // E-mail do usuário logado, usado para localizar memórias que outras
  // contas compartilharam com este usuário (vínculo por e-mail do contato).
  static String? usuarioEmail;

  static bool get isConfigured => _anonKey.isNotEmpty;

  static const _authRefreshTokenKey = 'aeterna.auth.refresh_token';
  static const _authSessionModeKey = 'aeterna.auth.session_mode';
  static const _secureStorage = FlutterSecureStorage();

  static SupabaseClient? _client;

  /// Getter público (Sprint H) — usado por `PessoaTimelineService` para
  /// chamar funções RPC do Supabase sem precisar replicar a inicialização
  /// do cliente. Lança exceção se `isConfigured` for false; para
  /// checagem segura, sempre prefira `isConfigured` antes de chamar.
  static SupabaseClient get supabaseClient {
    if (!isConfigured) {
      throw Exception('SUPABASE_ANON_KEY não configurada.');
    }
    return _client ??= _criarClient();
  }

  static SupabaseClient get _supabase {
    if (!isConfigured) {
      throw Exception('SUPABASE_ANON_KEY não configurada.');
    }
    // BUG 2: o fluxo padrão do pacote `supabase` é PKCE, que exige um
    // `GotrueAsyncStorage` para guardar o code_verifier localmente. Como
    // este cliente não fornece esse storage (nem há tela de callback para
    // trocar o "code" recebido por e-mail), qualquer chamada de auth como
    // `resetPasswordForEmail` acabava caindo em `_asyncStorage!.setItem(...)`
    // com `_asyncStorage == null`, gerando
    // "Null check operator used on a null value". Usamos o fluxo `implicit`,
    // que não depende de storage local — o link recebido por e-mail já
    // contém o token de redefinição de senha diretamente.
    return _client ??= _criarClient();
  }

  static SupabaseClient _criarClient() {
    final client = SupabaseClient(
      _url,
      _anonKey,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    client.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedOut) {
        _secureStorage.delete(key: _authRefreshTokenKey);
        _secureStorage.delete(key: _authSessionModeKey);
      } else if (event.session != null) {
        _guardarRefreshToken();
      }
    });
    return client;
  }

  static Future<int?> obterUsuarioIdPorEmail(String email) async {
    if (!isConfigured) return null;
    try {
      final rows = await _supabase
          .from('pessoas')
          .select('id, situacao')
          .eq('email', email.trim().toLowerCase())
          .order('situacao', ascending: true)
          .limit(1);
      if (rows.isEmpty) return null;
      return (rows.first['id'] as num).toInt();
    } catch (_) {
      return null;
    }
  }

  static Future<int?> autenticarUsuario(String email, String senha) async {
    return _autenticarViaBridge(email: email, senha: senha);
  }

  static Future<int?> restaurarSessaoAuth() async {
    if (!isConfigured) return null;
    try {
      final refreshToken = await _secureStorage.read(key: _authRefreshTokenKey);
      final sessionMode = await _secureStorage.read(key: _authSessionModeKey);
      if (refreshToken == null || refreshToken.isEmpty) {
        return sessionMode == 'supabase_auth' ? -1 : null;
      }
      final response = await _supabase.auth.setSession(refreshToken);
      final authUserId = response.user?.id;
      if (authUserId == null) throw const AuthException('Sessao Auth invalida');
      final rows = await _supabase
          .from('pessoas')
          .select('id')
          .eq('auth_user_id', authUserId)
          .eq('tipo', 'humano')
          .limit(1);
      if (rows.isEmpty) throw const AuthException('Pessoa Auth nao encontrada');
      final pessoaId = (rows.first['id'] as num).toInt();
      await _guardarRefreshToken();
      usuarioId = pessoaId;
      legadoUsuarioId = null;
      return pessoaId;
    } catch (e) {
      // Falhas de rede não invalidam uma sessão ainda recuperável. O caller
      // pode continuar com a identidade persistida e tentar novamente depois.
      if (_ehFalhaTransitoriaAuth(e)) {
        print('[PessoaRepo] restauracao de sessao adiada: $e');
        return null;
      }
      await _secureStorage.delete(key: _authRefreshTokenKey);
      await _secureStorage.delete(key: _authSessionModeKey);
      try {
        await _supabase.auth.signOut();
      } catch (_) {}
      print('[PessoaRepo] sessao Auth invalida: $e');
      return -1;
    }
  }

  static bool _ehFalhaTransitoriaAuth(Object erro) {
    if (erro is AuthRetryableFetchException) return true;
    final texto = erro.toString().toLowerCase();
    return texto.contains('socketexception') ||
        texto.contains('timeout') ||
        texto.contains('failed host lookup') ||
        texto.contains('network is unreachable') ||
        texto.contains('connection reset');
  }

  static Future<bool> temSessaoAuthPersistida() async {
    final token = await _secureStorage.read(key: _authRefreshTokenKey);
    return token != null && token.isNotEmpty;
  }

  static Future<void> encerrarSessaoAuth() async {
    try {
      if (isConfigured) await _supabase.auth.signOut();
    } finally {
      StorageAccessService.clearCache();
      await _secureStorage.delete(key: _authRefreshTokenKey);
      await _secureStorage.delete(key: _authSessionModeKey);
    }
  }

  static Future<void> _guardarRefreshToken() async {
    final refreshToken = _supabase.auth.currentSession?.refreshToken;
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _secureStorage.write(
        key: _authRefreshTokenKey,
        value: refreshToken,
      );
      await _secureStorage.write(
        key: _authSessionModeKey,
        value: 'supabase_auth',
      );
    }
  }

  static Future<int?> criarUsuario({
    required String nome,
    required String sobrenome,
    required String email,
    required String senha,
  }) async {
    return _autenticarViaBridge(
      email: email,
      senha: senha,
      nome: nome,
      sobrenome: sobrenome,
    );
  }

  static Future<int?> _autenticarViaBridge({
    required String email,
    required String senha,
    String? nome,
    String? sobrenome,
  }) async {
    if (!isConfigured) return null;
    try {
      final response = await _supabase.functions.invoke(
        'auth-identity-bridge',
        body: {
          'email': email.trim().toLowerCase(),
          'password': senha,
          if (nome != null) 'nome': nome.trim(),
          if (sobrenome != null) 'sobrenome': sobrenome.trim(),
        },
      );
      if (response.status != 200 || response.data is! Map) return null;
      final data = Map<String, dynamic>.from(response.data as Map);
      final refreshToken = data['refresh_token'] as String?;
      final pessoaId = (data['pessoa_id'] as num?)?.toInt();
      final authUserId = data['user_id'] as String?;
      if (refreshToken == null || pessoaId == null || authUserId == null) {
        return null;
      }
      final authResponse = await _supabase.auth.setSession(refreshToken);
      if (authResponse.user?.id != authUserId) return null;
      await _guardarRefreshToken();
      return pessoaId;
    } catch (e) {
      print('[PessoaRepo] bridge de autenticacao indisponivel: $e');
      return null;
    }
  }

  // ── CONTATOS (Supabase) ──

  /// Retorna pessoas relacionadas a [pessoaId] via `pessoas_relacionamentos`.
  /// Mapa: `outraPessoaId → rotulo` (ex: "Pai", "Esposo(a)", "Filho(a)").
  /// NUNCA usa `pessoas.parentesco` (rótulo do criador) — só o grafo real.
  static Future<Map<int, String>> listarRelacionados(int pessoaId) async {
    if (!isConfigured) return {};
    try {
      final rowsA = await _supabase
          .from('pessoas_relacionamentos')
          .select('pessoa_b_id, relacao_b_para_a')
          .eq('pessoa_a_id', pessoaId);
      final map = <int, String>{
        for (final r in rowsA)
          (r['pessoa_b_id'] as num).toInt():
              (r['relacao_b_para_a'] as String?) ?? '',
      };
      // Completa lado B (dados legados sem linha direta).
      final rowsB = await _supabase
          .from('pessoas_relacionamentos')
          .select('pessoa_a_id, relacao_a_para_b')
          .eq('pessoa_b_id', pessoaId);
      for (final r in rowsB) {
        final outraId = (r['pessoa_a_id'] as num).toInt();
        if (map.containsKey(outraId)) continue;
        final rot = (r['relacao_a_para_b'] as String?) ?? '';
        if (rot.isNotEmpty) map[outraId] = rot;
      }
      return map;
    } catch (e) {
      print('[PessoaRepo] listarRelacionados() ERRO: $e');
      return {};
    }
  }

  static Future<List<Pessoa>> listar() async {
    if (!isConfigured) return [];
    final sw = Stopwatch()..start();
    try {
      // S.9.3.2 (multi-conta) — CAUSA: sem filtro, contatos de OUTRO
      // usuário (ex.: os do Darlan) apareciam na conta da Alice.
      // Escopo correto: apenas relações que envolvem o usuário logado.
      final relRows = await _supabase
          .from('pessoas_relacionamentos')
          .select('pessoa_a_id, pessoa_b_id')
          .or('pessoa_a_id.eq.$usuarioId,pessoa_b_id.eq.$usuarioId');
      print(
        '[PERF] query=listar.relacionamentos duracao_ms=${sw.elapsedMilliseconds} linhas=${relRows.length}',
      );
      final ids = <int>{usuarioId};
      for (final r in relRows) {
        ids.add((r['pessoa_a_id'] as num).toInt());
        ids.add((r['pessoa_b_id'] as num).toInt());
      }
      if (ids.isEmpty) return [];
      final t2 = Stopwatch()..start();
      // Soft-delete some das listas; criado_por_id para regra de exclusao.
      final rows = await _supabase
          .from('pessoas')
          .select(
            'id, nome, sobrenome, email, telefone, tipo, especie, raca, '
            'data_nascimento, foto_perfil, situacao, falecido, created_at, '
            'criado_por_id',
          )
          .inFilter('id', ids.toList())
          .neq('situacao', 'inativo')
          .order('nome');
      print(
        '[PERF] query=listar.pessoas duracao_ms=${t2.elapsedMilliseconds} linhas=${rows.length} total_ms=${sw.elapsedMilliseconds}',
      );
      final pessoas = rows.map((r) => Pessoa.fromMap(r)).toList();
      final semFoto = [
        for (final p in pessoas)
          if (p.falecido && (p.fotoUrl == null || p.fotoUrl!.isEmpty)) p.id,
      ];
      if (semFoto.isEmpty) return pessoas;
      final viaMem = await fotosPerfilViaMemorial(semFoto);
      if (viaMem.isEmpty) return pessoas;
      return [
        for (final p in pessoas)
          viaMem.containsKey(p.id) ? p.copyWith(fotoBase64: viaMem[p.id]) : p,
      ];
    } catch (e) {
      print('[PessoaRepo] listar() ERRO: $e');
      return [];
    }
  }

  /// Identidades disponíveis para participar de uma memória.
  /// Diferente de [listar], não depende de já existir relacionamento: a
  /// política de `pessoas` autoriza os registros criados pelo usuário,
  /// contatos pendentes e relações formais.
  static Future<List<Pessoa>> listarPessoasParaMemoria() async {
    if (!isConfigured) return const [];
    final rows = await _supabase
        .from('pessoas')
        .select(
          'id, nome, sobrenome, email, telefone, tipo, especie, raca, '
          'data_nascimento, foto_perfil, situacao, falecido, created_at, '
          'criado_por_id',
        )
        .neq('situacao', 'inativo')
        .order('nome')
        .order('sobrenome');
    return rows.map((row) => Pessoa.fromMap(row)).toList();
  }

  static Future<int?> salvar(Pessoa pessoa, {bool isUpdate = false}) async {
    if (!isConfigured) return null;

    print(
      '[PessoaRepo] salvar() isUpdate=$isUpdate nome=${pessoa.nome} id=${pessoa.id}',
    );

    String? fotoUrl = pessoa.fotoUrl;

    // Se houver bytes locais de foto nova, faz o upload para o Storage primeiro.
    // S.9.3.1 — uploadFoto() é puro (só sobe o arquivo e retorna a URL).
    // A URL é gravada APENAS na linha desta pessoa (filtro id = pessoa.id
    // abaixo). Nunca toca em pessoas.id = usuarioId.
    if (pessoa.fotoBytes != null) {
      print(
        '[PET_PHOTO] pet_id=${pessoa.id} usuario_logado_id=$usuarioId (upload via salvar)',
      );
      final url = await uploadFoto(
        pessoa.fotoBytes!,
        'contato_${pessoa.id}.jpg',
      );
      if (url != null) {
        fotoUrl = url;
      }
    }

    final data = <String, dynamic>{
      'nome': pessoa.nome,
      'tipo': pessoa.tipo,
      'situacao': pessoa.situacao,
    };
    // criado_por_id só no INSERT — nunca sobrescrever o criador original no UPDATE
    // (apagaria a regra "só quem criou pode excluir").
    // S.9.3.1 — espécie/raça: somente para pets; nunca gravadas em humanos.
    if (pessoa.isPet) {
      if (pessoa.especie != null && pessoa.especie!.trim().isNotEmpty) {
        data['especie'] = pessoa.especie!.trim();
      }
      // raca pode ser explicitamente limpa (string vazia → null no banco)
      data['raca'] = (pessoa.raca == null || pessoa.raca!.trim().isEmpty)
          ? null
          : pessoa.raca!.trim();
    }
    if (pessoa.apelido != null && pessoa.apelido!.isNotEmpty) {
      data['sobrenome'] = pessoa.apelido;
    }
    if (pessoa.dataNascimento != null) {
      data['data_nascimento'] =
          '${pessoa.dataNascimento!.year}-${pessoa.dataNascimento!.month.toString().padLeft(2, '0')}-${pessoa.dataNascimento!.day.toString().padLeft(2, '0')}';
    }
    if (fotoUrl != null) {
      data['foto_perfil'] = fotoUrl;
    }
    if (pessoa.email != null) {
      data['email'] = pessoa.email;
    }
    if (pessoa.telefone != null) {
      data['telefone'] = pessoa.telefone;
    }

    try {
      if (isUpdate) {
        final atual = await _supabase
            .from('pessoas')
            .select('id, criado_por_id')
            .eq('id', pessoa.id)
            .maybeSingle();
        if (atual == null) return null;
        final criadoPorId = (atual['criado_por_id'] as num?)?.toInt();
        if (pessoa.id != usuarioId && criadoPorId != usuarioId) return null;
        await _supabase.from('pessoas').update(data).eq('id', pessoa.id);
        return pessoa.id;
      } else {
        data['criado_por_id'] = usuarioId;
        data['created_at'] = pessoa.createdAt.toIso8601String();
        final result = await _supabase
            .from('pessoas')
            .insert(data)
            .select('id')
            .single();
        return result['id'] as int?;
      }
    } catch (e) {
      print('[PessoaRepo] salvar() ERRO: $e');
      return null;
    }
  }

  /// Soft-delete de contato/pet (`situacao='inativo'`).
  ///
  /// Regras: só o criador (`criado_por_id == usuarioId`); só se
  /// `situacao != 'ativo'`. Retorna `null` em sucesso; senão código:
  /// `nao_configurado` | `nao_encontrada` | `nao_criador` | `conta_ativa` | `falha`.
  static Future<String?> remover(int pessoaId) async {
    if (!isConfigured) return 'nao_configurado';
    try {
      final rows = await _supabase
          .from('pessoas')
          .select('id, criado_por_id, situacao')
          .eq('id', pessoaId)
          .limit(1);
      if (rows.isEmpty) return 'nao_encontrada';
      final row = rows.first;
      final criador = (row['criado_por_id'] as num?)?.toInt();
      final situacao = (row['situacao'] as String?) ?? 'pendente';

      if (criador != usuarioId) return 'nao_criador';
      if (situacao == 'ativo') return 'conta_ativa';

      await _supabase
          .from('conteudo_permissoes')
          .delete()
          .eq('pessoa_id', pessoaId);

      final atualizados = await _supabase
          .from('pessoas')
          .update({'situacao': 'inativo'})
          .eq('id', pessoaId)
          .eq('criado_por_id', usuarioId)
          .neq('situacao', 'ativo')
          .select('id');
      if (atualizados.isEmpty) return 'falha';
      return null;
    } catch (e) {
      print('[PessoaRepo] remover() ERRO: $e');
      return 'falha';
    }
  }

  static Future<void> limparVinculosMemoria(int memoriaId) async {
    if (!isConfigured) return;
    await _exigirDonoMemoria(memoriaId);
    try {
      await _supabase
          .from('conteudo_permissoes')
          .delete()
          .eq('conteudo_id', memoriaId)
          .eq('tipo_conteudo', 'memoria');
    } catch (_) {}
  }

  static Future<void> atualizarMemoria({
    required int memoriaId,
    required String titulo,
    required String contexto,
    required String categoria,
    DateTime? dataEvento,
    bool? isCompartilhada,
  }) async {
    if (!isConfigured) return;
    final data = <String, dynamic>{
      'titulo': titulo,
      'conteudo': contexto,
      'categoria': categoria,
    };
    if (dataEvento != null) {
      data['data_evento'] =
          '${dataEvento.year}-${dataEvento.month.toString().padLeft(2, '0')}-${dataEvento.day.toString().padLeft(2, '0')}';
    }
    if (isCompartilhada != null) {
      data['visibilidade'] = isCompartilhada ? 'contatos' : 'privado';
    }
    final updated = await _supabase
        .from('memorias')
        .update(data)
        .eq('id', memoriaId)
        .eq('usuario_id', usuarioId)
        .select('id')
        .maybeSingle();
    if (updated == null) {
      throw StateError(
        'Memória não encontrada ou sem autorização para edição.',
      );
    }
  }

  static Future<String?> uploadFotoMemoria({
    required int memoriaId,
    required Uint8List bytes,
    required String nomeArquivo,
  }) async {
    if (!isConfigured) return null;
    await _exigirDonoMemoria(memoriaId);

    final nomeSeguro = nomeArquivo.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    final caminho =
        'usuario_$usuarioId/app_mobile/${DateTime.now().millisecondsSinceEpoch}_$nomeSeguro';

    final reservation = await _supabase.rpc(
      'billing_reserve_storage',
      params: {
        'p_idempotency_key': 'foto:$caminho',
        'p_bucket_id': 'fotos',
        'p_object_path': caminho,
        'p_reserved_bytes': bytes.length,
      },
    );
    final reservationId = (reservation['id'] as num).toInt();
    try {
      await _supabase.storage
          .from('fotos')
          .uploadBinary(
            caminho,
            bytes,
            fileOptions: FileOptions(
              contentType: nomeArquivo.endsWith('.png')
                  ? 'image/png'
                  : 'image/jpeg',
              upsert: false,
            ),
          );
      await _supabase.rpc(
        'billing_confirm_storage',
        params: {
          'p_reservation_id': reservationId,
          'p_actual_bytes': bytes.length,
          'p_content_type': nomeArquivo.endsWith('.png')
              ? 'image/png'
              : 'image/jpeg',
        },
      );
    } catch (_) {
      await _supabase.rpc(
        'billing_release_storage',
        params: {'p_reservation_id': reservationId},
      );
      rethrow;
    }

    final publicUrl = StorageAccessService.normalizePath(caminho);

    final foto = await _supabase
        .from('fotos')
        .insert({
          'usuario_id': usuarioId,
          'titulo': 'Foto da memória',
          'caminho_arquivo': publicUrl,
        })
        .select('id')
        .single();

    final fotoId = (foto['id'] as num).toInt();

    await _supabase.from('memoria_fotos').insert({
      'memoria_id': memoriaId,
      'foto_id': fotoId,
    });

    return publicUrl;
  }

  static Future<void> removerFotosDaMemoria(int memoriaId) async {
    if (!isConfigured) return;
    await _exigirDonoMemoria(memoriaId);
    final vinculos = await _supabase
        .from('memoria_fotos')
        .select('foto_id, fotos(caminho_arquivo)')
        .eq('memoria_id', memoriaId);
    for (final v in vinculos) {
      final fotoId = (v['foto_id'] as num).toInt();
      final foto = v['fotos'];
      final caminho = foto is Map ? foto['caminho_arquivo'] as String? : null;
      if (caminho != null && caminho.isNotEmpty) {
        await _removerObjetoStorage(caminho);
      }
      await _supabase.from('memoria_fotos').delete().eq('foto_id', fotoId);
      await _supabase.from('fotos').delete().eq('id', fotoId);
    }
  }

  static Future<String?> uploadVideoMemoria({
    required int memoriaId,
    required Uint8List bytes,
    required String nomeArquivo,
  }) async {
    if (!isConfigured) return null;
    await _exigirDonoMemoria(memoriaId);

    final nomeSeguro = nomeArquivo.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    final caminho =
        'usuario_$usuarioId/app_mobile/${DateTime.now().millisecondsSinceEpoch}_$nomeSeguro';

    final reservation = await _supabase.rpc(
      'billing_reserve_storage',
      params: {
        'p_idempotency_key': 'video:$caminho',
        'p_bucket_id': 'fotos',
        'p_object_path': caminho,
        'p_reserved_bytes': bytes.length,
      },
    );
    final reservationId = (reservation['id'] as num).toInt();
    try {
      await _supabase.storage
          .from('fotos')
          .uploadBinary(
            caminho,
            bytes,
            fileOptions: FileOptions(contentType: 'video/mp4', upsert: false),
          );
      await _supabase.rpc(
        'billing_confirm_storage',
        params: {
          'p_reservation_id': reservationId,
          'p_actual_bytes': bytes.length,
          'p_content_type': 'video/mp4',
        },
      );

      final publicUrl = StorageAccessService.normalizePath(caminho);

      final video = await _supabase
          .from('videos')
          .insert({
            'usuario_id': usuarioId,
            'titulo': 'Vídeo da memória',
            'caminho_arquivo': publicUrl,
          })
          .select('id')
          .single();

      final videoId = (video['id'] as num).toInt();

      await _supabase.from('memoria_videos').insert({
        'memoria_id': memoriaId,
        'video_id': videoId,
      });

      return publicUrl;
    } catch (e) {
      try {
        await _supabase.rpc(
          'billing_release_storage',
          params: {'p_reservation_id': reservationId},
        );
      } catch (_) {}
      print('[PessoaRepo] uploadVideoMemoria ERRO: $e');
      rethrow;
    }
  }

  static Future<void> removerVideosDaMemoria(int memoriaId) async {
    if (!isConfigured) return;
    await _exigirDonoMemoria(memoriaId);
    final vinculos = await _supabase
        .from('memoria_videos')
        .select('video_id, videos(caminho_arquivo)')
        .eq('memoria_id', memoriaId);
    for (final v in vinculos) {
      final videoId = (v['video_id'] as num).toInt();
      final video = v['videos'];
      final caminho = video is Map ? video['caminho_arquivo'] as String? : null;
      if (caminho != null && caminho.isNotEmpty) {
        await _removerObjetoStorage(caminho);
      }
      await _supabase.from('memoria_videos').delete().eq('video_id', videoId);
      await _supabase.from('videos').delete().eq('id', videoId);
    }
  }

  static Future<void> _removerObjetoStorage(String caminho) async {
    final path = StorageAccessService.normalizePath(caminho);
    if (path.isEmpty) return;
    await _supabase.storage.from('fotos').remove([path]);
    await _supabase.rpc(
      'billing_delete_storage',
      params: {'p_bucket_id': 'fotos', 'p_object_path': path},
    );
  }

  // ── USUÁRIO (Supabase pessoas) ──

  static Future<Map<String, dynamic>?> obterUsuario() async {
    if (!isConfigured) return null;
    try {
      final rows = await _supabase
          .from('pessoas')
          .select(
            'nome, sobrenome, email, telefone, data_nascimento, foto_perfil, tipo, auth_user_id',
          )
          .eq('id', usuarioId);
      if (rows.isEmpty) return null;
      return rows.first as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// S.9.3.2 — ids de pessoas/pets que já possuem memorial vinculado.
  /// Regra do Darlan: quem tem memorial SAI das listas Pessoas/Pets
  /// (sem cortar vínculos nem excluir memórias — vive no memorial).
  static Future<Set<int>> listarPessoasComMemorial() async {
    if (!isConfigured) return {};
    try {
      final rows = await _supabase.from('memorial_pessoas').select('pessoa_id');
      return {
        for (final r in rows)
          if (r['pessoa_id'] != null) (r['pessoa_id'] as num).toInt(),
      };
    } catch (e) {
      print('[PessoaRepo] listarPessoasComMemorial ERRO: $e');
      return {};
    }
  }

  /// Busca uma única pessoa pelo ID (evita carregar toda a lista).
  static Future<Pessoa?> obterPorId(int id) async {
    if (!isConfigured) return null;
    try {
      final rows = await _supabase
          .from('pessoas')
          .select(
            'id, nome, sobrenome, email, telefone, tipo, especie, raca, '
            'data_nascimento, foto_perfil, situacao, falecido, created_at, '
            'criado_por_id',
          )
          .eq('id', id)
          .limit(1);
      if (rows.isEmpty) return null;
      final pessoa = Pessoa.fromMap(rows.first as Map<String, dynamic>);
      if (!pessoa.falecido ||
          (pessoa.fotoUrl != null && pessoa.fotoUrl!.isNotEmpty)) {
        return pessoa;
      }
      final viaMem = await fotosPerfilViaMemorial([pessoa.id]);
      final url = viaMem[pessoa.id];
      return url == null ? pessoa : pessoa.copyWith(fotoBase64: url);
    } catch (_) {
      return null;
    }
  }

  /// IDs das memórias em que [pessoaId] é participante — query direta e
  /// filtrada (substitui listarVinculos() + filtro client-side, que é lento).
  /// NÃO é patrimônio: aparição ≠ ownership (use [contarMemoriasPublicadas]).
  static Future<List<int>> listarMemoriasVinculadas(int pessoaId) async {
    if (!isConfigured) return [];
    try {
      final rows = await _supabase
          .from('conteudo_permissoes')
          .select('conteudo_id')
          .eq('tipo_conteudo', 'memoria')
          .eq('papel', 'participante')
          .eq('pessoa_id', pessoaId);
      return rows.map<int>((r) => (r['conteudo_id'] as num).toInt()).toList();
    } catch (_) {
      return [];
    }
  }

  /// Busca uma memória por id (com foto/vídeo). Usado quando o id vem do
  /// perfil/pet e NÃO está na lista em memória da Home — evita o fallback
  /// errado para a primeira memória da lista (ex.: "Gol no Morumbi").
  static Future<Memoria?> obterMemoriaPorId(int memoriaId) async {
    if (!isConfigured || memoriaId <= 0) return null;
    try {
      final rows = await _supabase
          .from('memorias')
          .select(
            'id, titulo, conteudo, categoria, data_criacao, data_evento, usuario_id',
          )
          .eq('id', memoriaId)
          .limit(1);
      if (rows.isEmpty) return null;
      final row = rows.first as Map<String, dynamic>;

      String? fotoUrl;
      final vinculosFoto = await _supabase
          .from('memoria_fotos')
          .select('foto_id')
          .eq('memoria_id', memoriaId)
          .limit(1);
      if (vinculosFoto.isNotEmpty) {
        final fotoId = (vinculosFoto.first['foto_id'] as num).toInt();
        final fotos = await _supabase
            .from('fotos')
            .select('caminho_arquivo')
            .eq('id', fotoId)
            .limit(1);
        if (fotos.isNotEmpty) {
          fotoUrl = fotos.first['caminho_arquivo'] as String?;
        }
      }

      final videoUrl = await obterVideoDaMemoria(memoriaId);
      final fotoResolvida = resolverUrlFoto(fotoUrl) ?? fotoUrl;
      final videoResolvido = resolverUrlFoto(videoUrl) ?? videoUrl;
      return Memoria.fromMap(
        row,
        fotoUrl: fotoResolvida,
        videoUrl: videoResolvido,
        temVideo:
            (videoResolvido != null && videoResolvido.isNotEmpty) ||
            (videoUrl != null && videoUrl.isNotEmpty),
        donoUsuarioId: (row['usuario_id'] as num?)?.toInt(),
      );
    } catch (e) {
      print('[PessoaRepo] obterMemoriaPorId($memoriaId) ERRO: $e');
      return null;
    }
  }

  /// Contagem de memórias que cada pessoa PUBLICOU (`memorias.usuario_id`).
  /// Participar/receber share NÃO conta. Pendente sem publicações → 0.
  static Future<Map<int, int>> contarMemoriasPublicadas(
    Iterable<int> pessoaIds,
  ) async {
    if (!isConfigured) return {};
    final ids = pessoaIds.where((id) => id > 0).toSet().toList();
    if (ids.isEmpty) return {};
    try {
      final rows = await _supabase
          .from('memorias')
          .select('usuario_id')
          .inFilter('usuario_id', ids);
      final map = <int, int>{};
      for (final r in rows) {
        final uid = (r['usuario_id'] as num?)?.toInt();
        if (uid == null) continue;
        map[uid] = (map[uid] ?? 0) + 1;
      }
      return map;
    } catch (e) {
      print('[PessoaRepo] contarMemoriasPublicadas ERRO: $e');
      return {};
    }
  }

  /// S.9.4d — mapa pessoa_id → memorial_id (para o Mapa da Família).
  static Future<Map<int, int>> mapaPessoaMemorial() async {
    if (!isConfigured) return {};
    try {
      final rows = await _supabase
          .from('memorial_pessoas')
          .select('memorial_id, pessoa_id');
      return {
        for (final r in rows)
          if (r['pessoa_id'] != null && r['memorial_id'] != null)
            (r['pessoa_id'] as num).toInt(): (r['memorial_id'] as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  /// True se o valor parece path do bucket Storage (não URL nem base64).
  static bool _pareceCaminhoStorage(String v) {
    final s = v.trim();
    if (s.startsWith('http://') || s.startsWith('https://')) return false;
    return s.startsWith('usuario_') ||
        s.startsWith('fotos/') ||
        (s.contains('/') && !s.contains(' '));
  }

  /// Normaliza `foto_perfil` (URL http ou path do bucket) para URL pública.
  static String? resolverUrlFoto(String? raw) {
    if (raw == null) return null;
    final v = raw.trim();
    if (v.isEmpty) return null;
    if (v.startsWith('http://') || v.startsWith('https://')) return v;
    if (!_pareceCaminhoStorage(v)) return null;
    if (!isConfigured) return null;
    try {
      final path = v.startsWith('fotos/') ? v.substring(6) : v;
      return path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> resolverUrlFotoAsync(String? raw) async {
    if (raw == null) return null;
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (!_pareceCaminhoStorage(value) &&
        !value.startsWith('http://') &&
        !value.startsWith('https://')) {
      return null;
    }
    if (!isConfigured) return null;
    try {
      final path = StorageAccessService.normalizePath(value);
      return await StorageAccessService(_supabase).signedUrl('fotos', path);
    } catch (_) {
      return null;
    }
  }

  /// Para falecidos sem foto em `pessoas`, usa `memoriais.foto_perfil`.
  /// NÃO aplica a vivos (participantes de memorial_pessoas).
  static Future<Map<int, String>> fotosPerfilViaMemorial(
    Iterable<int> pessoaIds,
  ) async {
    if (!isConfigured) return {};
    final ids = pessoaIds.toSet().toList();
    if (ids.isEmpty) return {};
    try {
      final falecidos = await _supabase
          .from('pessoas')
          .select('id')
          .inFilter('id', ids)
          .eq('falecido', true);
      final falecidoIds = <int>[
        for (final r in falecidos) (r['id'] as num).toInt(),
      ];
      if (falecidoIds.isEmpty) return {};

      final vinc = await _supabase
          .from('memorial_pessoas')
          .select('pessoa_id, memorial_id')
          .inFilter('pessoa_id', falecidoIds);
      if (vinc.isEmpty) return {};

      final memIds = <int>{
        for (final r in vinc)
          if (r['memorial_id'] != null) (r['memorial_id'] as num).toInt(),
      }.toList();
      if (memIds.isEmpty) return {};

      final memRows = await _supabase
          .from('memoriais')
          .select('id, foto_perfil')
          .inFilter('id', memIds);
      final fotoPorMemorial = <int, String>{};
      for (final r in memRows) {
        final url = resolverUrlFoto(r['foto_perfil'] as String?);
        if (url != null) {
          fotoPorMemorial[(r['id'] as num).toInt()] = url;
        }
      }
      if (fotoPorMemorial.isEmpty) return {};

      final out = <int, String>{};
      for (final r in vinc) {
        final pid = (r['pessoa_id'] as num).toInt();
        final mid = (r['memorial_id'] as num).toInt();
        final url = fotoPorMemorial[mid];
        if (url != null) out.putIfAbsent(pid, () => url);
      }
      return out;
    } catch (e) {
      print('[PessoaRepo] fotosPerfilViaMemorial ERRO: $e');
      return {};
    }
  }

  /// Se a pessoa falecida do memorial ainda nao tem foto, grava a do memorial.
  static Future<void> sincronizarFotoMemorialNaPessoa({
    required int memorialId,
    required String fotoUrl,
  }) async {
    if (!isConfigured || fotoUrl.trim().isEmpty) return;
    try {
      final pessoa = await obterPessoaDoMemorial(memorialId);
      if (pessoa == null || !pessoa.falecido) return;
      if (pessoa.fotoUrl != null && pessoa.fotoUrl!.isNotEmpty) return;
      await _supabase
          .from('pessoas')
          .update({
            'foto_perfil': fotoUrl,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', pessoa.id);
    } catch (e) {
      print('[PessoaRepo] sincronizarFotoMemorialNaPessoa ERRO: $e');
    }
  }

  /// S.9.4d — pessoa vinculada a um memorial (para "Definir relações").
  static Future<Pessoa?> obterPessoaDoMemorial(int memorialId) async {
    if (!isConfigured) return null;
    try {
      // memorial_pessoas pode ter VÁRIAS pessoas (o falecido que o memorial
      // representa + participantes). Antes usávamos .limit(1) sem ordem e
      // pegávamos uma pessoa ARBITRÁRIA (bug: "Conectando Beatriz..." no
      // memorial do Douglas). Agora escolhemos a pessoa que o memorial
      // REPRESENTA: nome igual ao do memorial > falecida > primeira.
      final memRows = await _supabase
          .from('memoriais')
          .select('nome')
          .eq('id', memorialId)
          .limit(1);
      final memNome = memRows.isNotEmpty
          ? ((memRows.first['nome'] as String?) ?? '').trim().toLowerCase()
          : '';

      final vinc = await _supabase
          .from('memorial_pessoas')
          .select('pessoa_id')
          .eq('memorial_id', memorialId);
      if (vinc.isEmpty) return null;
      final ids = vinc
          .where((r) => r['pessoa_id'] != null)
          .map<int>((r) => (r['pessoa_id'] as num).toInt())
          .toList();
      if (ids.isEmpty) return null;

      final pRows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome, tipo, falecido, foto_perfil')
          .inFilter('id', ids);
      if (pRows.isEmpty) return null;
      final pessoas = pRows
          .map((r) => Pessoa.fromMap(r as Map<String, dynamic>))
          .where((p) => !p.isPet)
          .toList();
      if (pessoas.isEmpty) return null;

      Pessoa? escolhida;
      if (memNome.isNotEmpty) {
        for (final p in pessoas) {
          if (p.nome.trim().toLowerCase() == memNome) {
            escolhida = p;
            break;
          }
        }
      }
      escolhida ??= pessoas.firstWhere(
        (p) => p.falecido,
        orElse: () => pessoas.first,
      );
      return escolhida;
    } catch (_) {
      return null;
    }
  }

  /// Resolve o parentesco de exibição para uma lista de memoriais colaborativos
  /// (que o usuário logado NÃO é dono). Retorna mapa memorial_id → label.
  ///
  /// Para cada memorial, identifica a pessoa representada (mesma lógica de
  /// `obterPessoaDoMemorial`) e busca o relacionamento entre o usuário logado
  /// e essa pessoa em `pessoas_relacionamentos`. Se não houver relacionamento,
  /// o memorial não aparece no mapa (sem label).
  static Future<Map<int, String>> parentescoMemoriaisColaborativos(
    List<int> memorialIds,
  ) async {
    final resultado = <int, String>{};
    if (!isConfigured || memorialIds.isEmpty) return resultado;

    try {
      // 1) Nomes dos memoriais + pessoas vinculadas (2 queries)
      final memRows = await _supabase
          .from('memoriais')
          .select('id, nome')
          .inFilter('id', memorialIds);
      final nomePorMemorial = <int, String>{};
      for (final r in memRows) {
        nomePorMemorial[(r['id'] as num).toInt()] =
            (r['nome'] as String?)?.trim().toLowerCase() ?? '';
      }

      final mpRows = await _supabase
          .from('memorial_pessoas')
          .select('memorial_id, pessoa_id')
          .inFilter('memorial_id', memorialIds);
      if (mpRows.isEmpty) return resultado;

      final todosPessoaIds = mpRows
          .map<int>((r) => (r['pessoa_id'] as num).toInt())
          .toSet()
          .toList();

      final pRows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome, tipo, falecido')
          .inFilter('id', todosPessoaIds);
      final pessoasPorId = <int, Map<String, dynamic>>{};
      for (final r in pRows) {
        pessoasPorId[(r['id'] as num).toInt()] = r as Map<String, dynamic>;
      }

      // 2) Para cada memorial, escolhe a pessoa representada
      final pessoaPorMemorial = <int, int>{};
      final pessoasDoMemorial = <int, List<int>>{};
      for (final r in mpRows) {
        final mId = (r['memorial_id'] as num).toInt();
        final pId = (r['pessoa_id'] as num).toInt();
        pessoasDoMemorial.putIfAbsent(mId, () => []).add(pId);
      }

      for (final mId in memorialIds) {
        final pIds = pessoasDoMemorial[mId];
        if (pIds == null || pIds.isEmpty) continue;
        final memNome = nomePorMemorial[mId] ?? '';

        // Filtra pets
        final humanos = pIds
            .where((id) => pessoasPorId[id]?['tipo'] != 'pet')
            .toList();
        if (humanos.isEmpty) continue;

        int escolhida;
        // Nome igual ao memorial > falecido > primeiro
        if (memNome.isNotEmpty) {
          final match = humanos.firstWhere((id) {
            final p = pessoasPorId[id];
            final nome = '${p?['nome'] ?? ''} ${p?['sobrenome'] ?? ''}'
                .trim()
                .toLowerCase();
            return nome == memNome;
          }, orElse: () => -1);
          if (match > 0) {
            escolhida = match;
            pessoaPorMemorial[mId] = escolhida;
            continue;
          }
        }
        final falecido = humanos.firstWhere(
          (id) => pessoasPorId[id]?['falecido'] == true,
          orElse: () => humanos.first,
        );
        pessoaPorMemorial[mId] = falecido;
      }

      // 3) Relacionamentos do usuário logado com essas pessoas
      final pessoaIds = pessoaPorMemorial.values.toSet().toList();
      if (pessoaIds.isEmpty) return resultado;

      final relRows = await _supabase
          .from('pessoas_relacionamentos')
          .select('pessoa_b_id, relacao_b_para_a')
          .eq('pessoa_a_id', usuarioId)
          .inFilter('pessoa_b_id', pessoaIds);
      final relPorPessoa = <int, String>{};
      for (final r in relRows) {
        final pId = (r['pessoa_b_id'] as num).toInt();
        final label = r['relacao_b_para_a'] as String?;
        if (label != null && label.isNotEmpty) {
          relPorPessoa[pId] = label;
        }
      }

      for (final mId in memorialIds) {
        final pId = pessoaPorMemorial[mId];
        if (pId != null && relPorPessoa.containsKey(pId)) {
          resultado[mId] = relPorPessoa[pId]!;
        }
      }
    } catch (e) {
      print('[PessoaRepo] parentescoMemoriaisColaborativos ERRO: $e');
    }
    return resultado;
  }

  static Future<void> salvarUsuario(Map<String, dynamic> data) async {
    if (!isConfigured) return;
    try {
      await _supabase.from('pessoas').update(data).eq('id', usuarioId);
    } catch (_) {}
  }

  /// S.9.3.1 — Upload PURO de foto para o Storage. Sobe o arquivo e retorna
  /// a URL pública. NÃO grava nada em `pessoas` — quem chama decide em qual
  /// linha a URL será gravada.
  ///
  /// CAUSA RAIZ do bug "foto do usuário substituída pela foto do pet":
  /// a versão anterior (uploadFotoPerfil) fazia
  ///   `salvarUsuario({'foto_perfil': publicUrl})`
  /// ou seja, UPDATE pessoas SET foto_perfil WHERE id = usuarioId — para
  /// QUALQUER foto (pet, contato...). Ao salvar a foto da Mili, o avatar do
  /// usuário logado era sobrescrito.
  static Future<String?> uploadFoto(Uint8List bytes, String nomeArquivo) async {
    if (!isConfigured) return null;

    final nomeSeguro = nomeArquivo.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    final caminho =
        'usuario_$usuarioId/app_mobile/perfil_${DateTime.now().millisecondsSinceEpoch}_$nomeSeguro';

    try {
      final contentType = nomeArquivo.endsWith('.png')
          ? 'image/png'
          : 'image/jpeg';
      final reservation = await _supabase.rpc(
        'billing_reserve_storage',
        params: {
          'p_idempotency_key': 'avatar:$caminho',
          'p_bucket_id': 'fotos',
          'p_object_path': caminho,
          'p_reserved_bytes': bytes.length,
        },
      );
      final reservationId = (reservation['id'] as num).toInt();
      try {
        await _supabase.storage
            .from('fotos')
            .uploadBinary(
              caminho,
              bytes,
              fileOptions: FileOptions(contentType: contentType, upsert: false),
            );
        await _supabase.rpc(
          'billing_confirm_storage',
          params: {
            'p_reservation_id': reservationId,
            'p_actual_bytes': bytes.length,
            'p_content_type': contentType,
          },
        );
      } catch (_) {
        try {
          await _supabase.rpc(
            'billing_release_storage',
            params: {'p_reservation_id': reservationId},
          );
        } catch (_) {}
        rethrow;
      }

      final publicUrl = StorageAccessService.normalizePath(caminho);
      print('[PET_PHOTO] storage_path=$caminho');
      print('[PET_PHOTO] public_url=$publicUrl');
      return publicUrl;
    } catch (e) {
      print('[PET_PHOTO] erro_upload=$e');
      return null;
    }
  }

  /// Uploada e associa o avatar de um pet em uma única confirmação de quota.
  /// A referência anterior só é substituída depois que o objeto existe e a
  /// reserva de armazenamento pode ser confirmada pelo backend.
  static Future<String?> salvarAvatarPet(
    int petId,
    Uint8List bytes,
    String nomeArquivo,
  ) async {
    if (!isConfigured) return null;
    final nomeSeguro = nomeArquivo.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    final caminho =
        'usuario_$usuarioId/app_mobile/pet_${petId}_${DateTime.now().millisecondsSinceEpoch}_$nomeSeguro';
    final contentType = nomeArquivo.toLowerCase().endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';
    int? reservationId;
    try {
      final reservation = await _supabase.rpc(
        'billing_reserve_storage',
        params: {
          'p_idempotency_key': 'avatar:pet:$petId:$caminho',
          'p_bucket_id': 'fotos',
          'p_object_path': caminho,
          'p_reserved_bytes': bytes.length,
        },
      );
      reservationId = (reservation['id'] as num).toInt();
      await _supabase.storage
          .from('fotos')
          .uploadBinary(
            caminho,
            bytes,
            fileOptions: FileOptions(contentType: contentType, upsert: false),
          );
      final result = await _supabase.rpc(
        'associar_avatar_pet',
        params: {
          'p_pet_id': petId,
          'p_reservation_id': reservationId,
          'p_bucket_id': 'fotos',
          'p_object_path': caminho,
          'p_actual_bytes': bytes.length,
          'p_content_type': contentType,
        },
      );
      return result['object_path'] as String? ?? caminho;
    } catch (_) {
      if (reservationId != null) {
        try {
          await _supabase.rpc(
            'billing_release_storage',
            params: {'p_reservation_id': reservationId},
          );
        } catch (_) {}
      }
      rethrow;
    }
  }

  static Future<void> removerAvatarPet(int petId) async {
    if (!isConfigured) return;
    await _supabase.rpc('remover_avatar_pet', params: {'p_pet_id': petId});
  }

  /// Upload da foto de perfil DO USUÁRIO LOGADO. Único lugar onde a URL é
  /// gravada em pessoas.id = usuarioId (usado apenas pela tela Perfil).
  static Future<String?> uploadFotoPerfil(
    Uint8List bytes,
    String nomeArquivo,
  ) async {
    final publicUrl = await uploadFoto(bytes, nomeArquivo);
    if (publicUrl != null) {
      print(
        '[PET_PHOTO] update_filter=pessoas.id=$usuarioId (perfil do usuário — intencional)',
      );
      await salvarUsuario({'foto_perfil': publicUrl});
    }
    return publicUrl;
  }

  static Future<void> excluirMemoriaCompleta(int memoriaId) async {
    if (!isConfigured) return;
    await _exigirDonoMemoria(memoriaId);
    // 1. Remover fotos e mídias vinculadas
    await removerFotosDaMemoria(memoriaId);
    // 2. Remover vídeos vinculados
    await removerVideosDaMemoria(memoriaId);
    // 3. Limpar vínculos de pessoas e compartilhamento
    await limparVinculosMemoria(memoriaId);
    // 4. Deletar o registro da memória em si
    final deleted = await _supabase
        .from('memorias')
        .delete()
        .eq('id', memoriaId)
        .eq('usuario_id', usuarioId)
        .select('id')
        .maybeSingle();
    if (deleted == null) {
      throw StateError(
        'Memória não encontrada ou sem autorização para exclusão.',
      );
    }
  }

  static Future<void> _exigirDonoMemoria(int memoriaId) async {
    final row = await _supabase
        .from('memorias')
        .select('id')
        .eq('id', memoriaId)
        .eq('usuario_id', usuarioId)
        .maybeSingle();
    if (row == null) {
      throw StateError('Memória não encontrada ou sem autorização.');
    }
  }

  /// Resultado honesto de "recuperar senha". SMTP do projeto NÃO está
  /// configurado — nunca fingir que o e-mail foi enviado.
  ///
  /// Códigos: `pendente` (ative via Criar conta), `sem_auth` (tem hash no
  /// app — use a senha do cadastro), `smtp_indisponivel` (Auth existe mas
  /// e-mail não sai), `nao_encontrado`.
  static Future<String> avaliarRecuperacaoSenha(String email) async {
    final emailLimpo = email.trim().toLowerCase();
    if (emailLimpo.isEmpty) return 'nao_encontrado';
    if (!isConfigured) return 'smtp_indisponivel';
    try {
      final rows = await _supabase
          .from('pessoas')
          .select('id, senha_hash, salt, auth_user_id, situacao, tipo')
          .eq('email', emailLimpo)
          .eq('tipo', 'humano')
          .limit(1);
      if (rows.isEmpty) return 'nao_encontrado';
      final row = rows.first;
      final hash = (row['senha_hash'] as String?) ?? '';
      final salt = (row['salt'] as String?) ?? '';
      final authId = row['auth_user_id'];
      if (hash.isEmpty || salt.isEmpty) return 'pendente';
      if (authId == null) return 'sem_auth';
      return 'smtp_indisponivel';
    } catch (_) {
      return 'smtp_indisponivel';
    }
  }

  @Deprecated('SMTP não configurado — use avaliarRecuperacaoSenha')
  static Future<void> recuperarSenha(String email) async {
    final codigo = await avaliarRecuperacaoSenha(email);
    throw Exception(codigo);
  }

  static Future<String?> obterVideoDaMemoria(int? memoriaId) async {
    if (!isConfigured || memoriaId == null) return null;
    try {
      final rows = await _supabase
          .from('memoria_videos')
          .select('video_id')
          .eq('memoria_id', memoriaId);
      if (rows.isEmpty) return null;
      final videoId = (rows.first['video_id'] as num).toInt();
      final videoRows = await _supabase
          .from('videos')
          .select('caminho_arquivo')
          .eq('id', videoId);
      if (videoRows.isEmpty) return null;
      return videoRows.first['caminho_arquivo'] as String?;
    } catch (_) {
      return null;
    }
  }

  static Future<void> atualizarVisibilidadeMemoria(
    int memoriaId,
    bool isCompartilhada,
  ) async {
    if (!isConfigured) return;
    final updated = await _supabase
        .from('memorias')
        .update({'visibilidade': isCompartilhada ? 'contatos' : 'privado'})
        .eq('id', memoriaId)
        .eq('usuario_id', usuarioId)
        .select('id')
        .maybeSingle();
    if (updated == null) {
      throw StateError(
        'Memória não encontrada ou sem autorização para edição.',
      );
    }
  }

  // ── VÍNCULOS (Supabase conteudo_permissoes) ──

  // S.9.3.2 — PARTICIPAR ≠ COMPARTILHAR (regra do Darlan).
  // A tabela conteudo_permissoes agora carrega `papel`:
  //   'participante'  → a pessoa APARECE na memória (as duas perguntas
  //                     da tela de memória existem porque são coisas
  //                     distintas)
  //   'compartilhado' → a pessoa apenas RECEBE ACESSO (e push)
  // Requer a migration sprint_s9_3_2_papel_permissao.sql.
  static Future<Map<int, List<int>>> _listarPermissoes(String papel) async {
    if (!isConfigured) return {};
    try {
      final rows = await _supabase
          .from('conteudo_permissoes')
          .select('conteudo_id, pessoa_id')
          .eq('tipo_conteudo', 'memoria')
          .eq('papel', papel);
      final map = <int, List<int>>{};
      for (final r in rows) {
        final memId = (r['conteudo_id'] as num).toInt();
        final pessoaId = (r['pessoa_id'] as num).toInt();
        map.putIfAbsent(memId, () => []).add(pessoaId);
      }
      return map;
    } catch (e) {
      print('[PessoaRepo] listar permissões ($papel) ERRO: $e');
      rethrow;
    }
  }

  static Future<Map<int, List<int>>> listarVinculos() =>
      _listarPermissoes('participante');

  static Future<void> _salvarPermissoes(
    int memoriaId,
    List<int> pessoaIds,
    String papel,
  ) async {
    if (!isConfigured) return;
    if (pessoaIds.any((id) => id <= 0)) {
      throw ArgumentError('Identidade inválida na lista de permissões.');
    }
    await _supabase.rpc(
      'substituir_permissoes_memoria',
      params: {
        'p_memoria_id': memoriaId,
        'p_pessoa_ids': pessoaIds.toSet().toList(),
        'p_papel': papel,
      },
    );
  }

  static Future<void> salvarVinculo(int memoriaId, List<int> pessoaIds) =>
      _salvarPermissoes(memoriaId, pessoaIds, 'participante');

  static Future<List<int>> obterPessoasDaMemoria(int? memoriaId) async {
    if (memoriaId == null) return [];
    final vinculos = await listarVinculos();
    return vinculos[memoriaId] ?? [];
  }

  // ── COMPARTILHAMENTO ≠ PARTICIPAÇÃO (papel separado na mesma tabela) ──

  static Future<Map<int, List<int>>> listarCompartilhamentos() =>
      _listarPermissoes('compartilhado');

  static Future<void> salvarCompartilhamento(
    int memoriaId,
    List<int> familiaresIds,
  ) async {
    await _salvarPermissoes(memoriaId, familiaresIds, 'compartilhado');
    // Trigger DB cria `notificacoes`; o app dispara send-push como fallback
    // se o Database Webhook do Dashboard não estiver configurado.
    if (familiaresIds.isNotEmpty && _pushDispatch != null) {
      try {
        await _pushDispatch!(familiaresIds);
      } catch (_) {}
    }
  }

  /// Registrado em `main.dart` após o bootstrap (evita import circular
  /// pessoa.dart ↔ push_notification_service.dart).
  static Future<void> Function(List<int> pessoaIds)? _pushDispatch;

  static void setPushDispatch(Future<void> Function(List<int>) fn) {
    _pushDispatch = fn;
  }

  static Future<List<int>> obterFamiliaresDaMemoria(int? memoriaId) async {
    // S.9.3.2 — compartilhados têm papel próprio; não confundir com
    // participantes.
    if (memoriaId == null) return [];
    final comp = await listarCompartilhamentos();
    return comp[memoriaId] ?? [];
  }

  // ── MEMÓRIAS COMPARTILHADAS COM O USUÁRIO LOGADO (Bug 1) ──
  //
  // Fonte PRIMÁRIA (Sprint de Vínculos Familiares): `conteudo_colaboradores`,
  // que grava a permissão real diretamente contra a CONTA (`usuario_id`) de
  // quem recebeu — sem depender de cruzamento por e-mail. É preenchida ao
  // aceitar um convite (`aceitarConviteFamiliar`) ou pelo backfill SQL para
  // compartilhamentos antigos.
  //
  // Fonte LEGADA (fallback, mantida por compatibilidade): cruza
  // `pessoas.email` (de QUALQUER dono) com o e-mail de login do usuário
  // atual, e busca vínculos em `conteudo_permissoes`. Cobre o caso de um
  // ambiente onde o backfill SQL ainda não foi rodado.
  static Future<Map<int, Map<String, dynamic>>>
  listarMemoriasCompartilhadasComigo() async {
    if (!isConfigured) return {};

    final resultado = <int, Map<String, dynamic>>{};

    // 1) Fonte primária: conteudo_colaboradores (conta real).
    try {
      final colaboracoes = await _supabase
          .from('conteudo_colaboradores')
          .select('conteudo_id, papel, concedido_por')
          .eq('tipo_conteudo', 'memoria')
          .eq('usuario_id', usuarioId);

      if (colaboracoes.isNotEmpty) {
        final donoIds = colaboracoes
            .map<int>((r) => (r['concedido_por'] as num?)?.toInt() ?? 0)
            .where((id) => id > 0)
            .toSet()
            .toList();
        final nomesPorDono = await _mapaNomesPorId(donoIds);

        for (final r in colaboracoes) {
          final memId = (r['conteudo_id'] as num).toInt();
          final donoId = (r['concedido_por'] as num?)?.toInt();
          resultado[memId] = {
            'usuario_id': donoId,
            'nome':
                (donoId != null && (nomesPorDono[donoId]?.isNotEmpty ?? false))
                ? nomesPorDono[donoId]
                : 'Familiar',
          };
        }
      }
    } catch (e) {
      print(
        '[PessoaRepo] listarMemoriasCompartilhadasComigo() (real) ERRO: $e',
      );
    }

    // 1b) S.9.3.2 — Fonte DIRETA (modelo atual): conteudo_permissoes com
    //     papel='compartilhado' apontando para a MINHA pessoa. É o que o
    //     app grava quando outro usuário compartilha comigo pelo seletor.
    try {
      final permsDiretas = await _supabase
          .from('conteudo_permissoes')
          .select('conteudo_id')
          .eq('tipo_conteudo', 'memoria')
          .eq('pessoa_id', usuarioId)
          .eq('papel', 'compartilhado');
      final memIds = [
        for (final r in permsDiretas) (r['conteudo_id'] as num).toInt(),
      ].where((id) => !resultado.containsKey(id)).toList();
      if (memIds.isNotEmpty) {
        final mems = await _supabase
            .from('memorias')
            .select('id, usuario_id')
            .inFilter('id', memIds)
            .neq('usuario_id', usuarioId); // só memórias de OUTROS donos
        final donoIds = mems
            .map<int>((r) => (r['usuario_id'] as num?)?.toInt() ?? 0)
            .where((id) => id > 0)
            .toSet()
            .toList();
        final nomesPorDono = await _mapaNomesPorId(donoIds);
        for (final r in mems) {
          final memId = (r['id'] as num).toInt();
          final donoId = (r['usuario_id'] as num?)?.toInt();
          resultado.putIfAbsent(
            memId,
            () => {
              'usuario_id': donoId,
              'nome':
                  (donoId != null &&
                      (nomesPorDono[donoId]?.isNotEmpty ?? false))
                  ? nomesPorDono[donoId]
                  : 'Familiar',
            },
          );
        }
      }
    } catch (e) {
      print(
        '[PessoaRepo] listarMemoriasCompartilhadasComigo() (direta) ERRO: $e',
      );
    }

    // 2) Fonte legada: cruzamento por e-mail (pessoas x conteudo_permissoes).
    if (usuarioEmail != null && usuarioEmail!.trim().isNotEmpty) {
      try {
        final email = usuarioEmail!.trim();

        final pessoasRows = await _supabase
            .from('pessoas')
            .select('id, criado_por_id')
            .eq('email', email.trim().toLowerCase());

        final donoPorContato = <int, int>{};
        for (final r in pessoasRows) {
          final donoId = (r['criado_por_id'] as num?)?.toInt();
          final pessoaId = (r['id'] as num?)?.toInt();
          if (donoId != null && pessoaId != null && donoId != usuarioId) {
            donoPorContato[pessoaId] = donoId;
          }
        }

        if (donoPorContato.isNotEmpty) {
          final permissoes = await _supabase
              .from('conteudo_permissoes')
              .select('conteudo_id, pessoa_id')
              .eq('tipo_conteudo', 'memoria')
              .inFilter('pessoa_id', donoPorContato.keys.toList());

          final donoPorMemoria = <int, int>{};
          for (final p in permissoes) {
            final memId = (p['conteudo_id'] as num).toInt();
            final pessoaId = (p['pessoa_id'] as num).toInt();
            final donoId = donoPorContato[pessoaId];
            if (donoId != null) donoPorMemoria[memId] = donoId;
          }

          if (donoPorMemoria.isNotEmpty) {
            final donoIds = donoPorMemoria.values.toSet().toList();
            final nomesPorDono = await _mapaNomesPorId(donoIds);

            for (final entry in donoPorMemoria.entries) {
              // Não sobrescreve se já veio da fonte primária (real).
              resultado.putIfAbsent(
                entry.key,
                () => {
                  'usuario_id': entry.value,
                  'nome': (nomesPorDono[entry.value]?.isNotEmpty ?? false)
                      ? nomesPorDono[entry.value]
                      : 'Familiar',
                },
              );
            }
          }
        }
      } catch (e) {
        print(
          '[PessoaRepo] listarMemoriasCompartilhadasComigo() (legado) ERRO: $e',
        );
      }
    }

    return resultado;
  }

  static Future<Map<int, String>> _mapaNomesPorId(List<int> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome')
          .inFilter('id', ids);
      return {
        for (final u in rows)
          (u['id'] as num).toInt(): '${u['nome'] ?? ''} ${u['sobrenome'] ?? ''}'
              .trim(),
      };
    } catch (_) {
      return {};
    }
  }

  // ── DATAS DE MEMÓRIA (Supabase memorias.data_evento) ──

  static Future<void> salvarDataMemoria(int memoriaId, DateTime data) async {
    if (!isConfigured) return;
    final dateStr =
        '${data.year}-${data.month.toString().padLeft(2, '0')}-${data.day.toString().padLeft(2, '0')}';
    final updated = await _supabase
        .from('memorias')
        .update({'data_evento': dateStr})
        .eq('id', memoriaId)
        .eq('usuario_id', usuarioId)
        .select('id')
        .maybeSingle();
    if (updated == null) {
      throw StateError(
        'Memória não encontrada ou sem autorização para edição.',
      );
    }
  }

  static Future<Map<int, DateTime>> carregarDatasMemorias() async {
    if (!isConfigured) return {};
    try {
      final rows = await _supabase
          .from('memorias')
          .select('id, data_evento')
          .not('data_evento', 'is', null);
      final result = <int, DateTime>{};
      for (final r in rows) {
        final dt = DateTime.tryParse('${r['data_evento']}');
        if (dt != null) result[(r['id'] as num).toInt()] = dt;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static Future<List<int>> obterPessoasDoMemorial(int memorialId) async {
    if (!isConfigured) return [];
    try {
      final rows = await _supabase
          .from('memorial_pessoas')
          .select('pessoa_id')
          .eq('memorial_id', memorialId);
      return rows.map<int>((r) => (r['pessoa_id'] as num).toInt()).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> atualizarPessoasDoMemorial(
    int memorialId,
    List<int> pessoaIds,
  ) async {
    if (!isConfigured) return;
    await _supabase
        .from('memorial_pessoas')
        .delete()
        .eq('memorial_id', memorialId);
    if (pessoaIds.isNotEmpty) {
      await _supabase
          .from('memorial_pessoas')
          .insert(
            pessoaIds
                .map((pid) => {'memorial_id': memorialId, 'pessoa_id': pid})
                .toList(),
          );
    }
  }

  // ── CONVITES FAMILIARES (vínculo bilateral real entre contas) ──
  //
  // Substitui o modelo frágil "contato por e-mail" (Bug 1): agora existe um
  // convite de verdade, com aceite explícito, que gera um vínculo bilateral
  // (`vinculos_familiares`) e, opcionalmente, já concede permissão de
  // colaboração num conteúdo específico (memória/memorial).

  /// Envia um convite para o e-mail informado. Se [tipoConteudoAlvo] e
  /// [conteudoIdAlvo] forem informados, ao aceitar o convite a pessoa já
  /// recebe automaticamente o [papelSugerido] (editor/colaborador/leitor)
  /// nesse conteúdo — ex.: convidar alguém direto para colaborar num
  /// memorial.
  /// S.9.4 — a pessoa (por e-mail) já possui CONTA na aEterna?
  /// Conta = auth_user_id preenchido (Supabase Auth) OU senha_hash
  /// (login legado, ex.: Alice). Ter e-mail cadastrado NÃO é ter conta.
  static Future<bool> temContaPorEmail(String email) async {
    if (!isConfigured) return false;
    try {
      final rows = await _supabase
          .from('pessoas')
          .select('id, auth_user_id, senha_hash')
          .eq('email', email.trim().toLowerCase());
      return rows.any(
        (r) => r['auth_user_id'] != null || r['senha_hash'] != null,
      );
    } catch (_) {
      return false;
    }
  }

  /// S.9.4 — já existe convite pendente equivalente para este e-mail?
  static Future<bool> convitePendenteParaEmail(String email) async {
    if (!isConfigured) return false;
    try {
      final rows = await _supabase
          .from('convites_familiares')
          .select('id')
          .eq('email_destino', email.trim().toLowerCase())
          .eq('usuario_origem_id', usuarioId)
          .eq('status', 'pendente')
          .limit(1);
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> enviarConviteFamiliar({
    required String email,
    int? pessoaId,
    String? tipoConteudoAlvo,
    int? conteudoIdAlvo,
    PapelColaborador? papelSugerido,
  }) async {
    if (!isConfigured) {
      throw Exception('SUPABASE_ANON_KEY não configurada.');
    }
    final emailLimpo = email.trim().toLowerCase();
    if (emailLimpo.isEmpty || !emailLimpo.contains('@')) {
      throw Exception('Informe um e-mail válido para o convite.');
    }
    if (emailLimpo == usuarioEmail?.trim().toLowerCase()) {
      throw Exception('Você não pode convidar a si mesmo.');
    }

    final data = await _supabase.rpc(
      'criar_convite_familiar_transacional',
      params: {
        'p_email_destino': emailLimpo,
        'p_pessoa_id': pessoaId,
        'p_tipo_conteudo_alvo': tipoConteudoAlvo,
        'p_conteudo_id_alvo': conteudoIdAlvo,
        'p_papel_sugerido': papelSugerido?.valor,
      },
    );
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  static Future<Map<String, dynamic>?> enviarConviteManual({
    required int pessoaId,
    String? tipoConteudoAlvo,
    int? conteudoIdAlvo,
    PapelColaborador? papelSugerido,
  }) async {
    if (!isConfigured) throw Exception('SUPABASE_ANON_KEY não configurada.');
    final data = await _supabase.rpc(
      'criar_convite_familiar_transacional',
      params: {
        'p_email_destino': null,
        'p_pessoa_id': pessoaId,
        'p_tipo_conteudo_alvo': tipoConteudoAlvo,
        'p_conteudo_id_alvo': conteudoIdAlvo,
        'p_papel_sugerido': papelSugerido?.valor,
      },
    );
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  static Future<Map<String, dynamic>> resolverConviteFamiliar(
    String token,
  ) async {
    final data = await _supabase.rpc(
      'resolver_convite_familiar_autenticado',
      params: {'p_token': token},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  static Future<Map<String, dynamic>> solicitarConfirmacaoIdentidadeConvite(
    int conviteId,
  ) async {
    final data = await _supabase.rpc(
      'solicitar_confirmacao_identidade_convite',
      params: {'p_convite_id': conviteId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  static Future<List<Map<String, dynamic>>>
  listarConfirmacoesIdentidadeConvite() async {
    final data = await _supabase.rpc('listar_confirmacoes_identidade_convite');
    return (data as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<Map<String, dynamic>> confirmarIdentidadeConvite(
    int solicitacaoId,
  ) async {
    final data = await _supabase.rpc(
      'confirmar_identidade_convite',
      params: {'p_solicitacao_id': solicitacaoId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  /// Convites PENDENTES endereçados ao e-mail do usuário logado.
  static Future<List<ConviteFamiliar>> listarConvitesRecebidos() async {
    if (!isConfigured || usuarioEmail == null || usuarioEmail!.isEmpty) {
      return [];
    }
    try {
      final data = await _supabase.rpc(
        'listar_convites_familiares_autenticado',
      );
      final rows = (data as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where(
            (row) =>
                row['status'] == 'pendente' &&
                (row['usuario_origem_id'] as num?)?.toInt() != usuarioId,
          )
          .toList();

      if (rows.isEmpty) return [];

      final origemIds = rows
          .map<int>((r) => (r['usuario_origem_id'] as num).toInt())
          .toSet()
          .toList();
      final pessoasRows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome')
          .inFilter('id', origemIds);
      final nomesPorId = <int, String>{
        for (final p in pessoasRows)
          (p['id'] as num).toInt(): '${p['nome'] ?? ''} ${p['sobrenome'] ?? ''}'
              .trim(),
      };

      return rows
          .map<ConviteFamiliar>(
            (r) => ConviteFamiliar.fromMap(
              r,
              nomeOrigem: nomesPorId[(r['usuario_origem_id'] as num).toInt()],
            ),
          )
          .toList();
    } catch (e) {
      print('[PessoaRepo] listarConvitesRecebidos() ERRO: $e');
      return [];
    }
  }

  /// Convites que o usuário logado enviou (para exibir status na tela de
  /// Pessoas: pendente/aceito/recusado).
  static Future<List<ConviteFamiliar>> listarConvitesEnviados() async {
    if (!isConfigured) return [];
    try {
      final data = await _supabase.rpc(
        'listar_convites_familiares_autenticado',
      );
      final rows = (data as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where(
            (row) => (row['usuario_origem_id'] as num?)?.toInt() == usuarioId,
          )
          .toList();
      return rows
          .map<ConviteFamiliar>((r) => ConviteFamiliar.fromMap(r))
          .toList();
    } catch (e) {
      print('[PessoaRepo] listarConvitesEnviados() ERRO: $e');
      return [];
    }
  }

  /// Aceita um convite: marca status='aceito', cria o vínculo familiar
  /// BILATERAL (duas linhas em `vinculos_familiares`) e, se o convite tinha
  /// um conteúdo-alvo, já concede a permissão correspondente.
  static Future<void> aceitarConviteFamiliar(ConviteFamiliar convite) async {
    if (!isConfigured || convite.id == null) return;
    await _supabase.rpc(
      'aceitar_convite_familiar_transacional',
      params: {'p_convite_id': convite.id},
    );
  }

  static Future<void> recusarConviteFamiliar(int conviteId) async {
    if (!isConfigured) return;
    await _supabase.rpc(
      'recusar_convite_familiar_transacional',
      params: {'p_convite_id': conviteId},
    );
  }

  static Future<Map<String, dynamic>> revogarConviteFamiliar(
    int conviteId,
  ) async {
    final data = await _supabase.rpc(
      'revogar_convite_familiar_transacional',
      params: {'p_convite_id': conviteId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  /// Familiares (contas reais) vinculados bilateralmente ao usuário logado.
  static Future<List<VinculoFamiliar>> listarVinculosFamiliares() async {
    if (!isConfigured) return [];
    try {
      final rows = await _supabase
          .from('vinculos_familiares')
          .select('vinculado_usuario_id')
          .eq('usuario_id', usuarioId);
      if (rows.isEmpty) return [];

      final ids = rows
          .map<int>((r) => (r['vinculado_usuario_id'] as num).toInt())
          .toList();
      final usuariosRows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome, email, foto_perfil')
          .inFilter('id', ids);

      return usuariosRows
          .map<VinculoFamiliar>(
            (u) => VinculoFamiliar(
              usuarioId: (u['id'] as num).toInt(),
              nome: '${u['nome'] ?? ''} ${u['sobrenome'] ?? ''}'.trim(),
              fotoUrl: u['foto_perfil'] as String?,
              email: u['email'] as String?,
            ),
          )
          .toList();
    } catch (e) {
      print('[PessoaRepo] listarVinculosFamiliares() ERRO: $e');
      return [];
    }
  }

  // ── PERMISSÕES GRANULARES (conteudo_colaboradores) ──

  /// Concede (ou atualiza) o papel de um colaborador real sobre um conteúdo.
  static Future<void> concederPermissaoConteudo({
    required String tipoConteudo,
    required int conteudoId,
    required int usuarioIdColaborador,
    required PapelColaborador papel,
    int? conviteId,
    int? concedidoPor,
  }) async {
    if (!isConfigured) return;
    await _supabase.from('conteudo_colaboradores').upsert({
      'tipo_conteudo': tipoConteudo,
      'conteudo_id': conteudoId,
      'usuario_id': usuarioIdColaborador,
      'papel': papel.valor,
      if (conviteId != null) 'convite_id': conviteId,
      'concedido_por': concedidoPor ?? usuarioId,
    }, onConflict: 'tipo_conteudo,conteudo_id,usuario_id');
  }

  /// Remove o acesso de um colaborador a um conteúdo.
  static Future<void> removerPermissaoConteudo({
    required String tipoConteudo,
    required int conteudoId,
    required int usuarioIdColaborador,
  }) async {
    if (!isConfigured) return;
    await _supabase
        .from('conteudo_colaboradores')
        .delete()
        .eq('tipo_conteudo', tipoConteudo)
        .eq('conteudo_id', conteudoId)
        .eq('usuario_id', usuarioIdColaborador);
  }

  /// Lista os colaboradores reais (com papel) de um conteúdo específico —
  /// usado pelo dono para gerenciar permissões.
  static Future<List<Colaborador>> listarColaboradoresDoConteudo(
    String tipoConteudo,
    int conteudoId,
  ) async {
    if (!isConfigured) return [];
    try {
      final rows = await _supabase
          .from('conteudo_colaboradores')
          .select('usuario_id, papel')
          .eq('tipo_conteudo', tipoConteudo)
          .eq('conteudo_id', conteudoId);
      if (rows.isEmpty) return [];

      final ids = rows
          .map<int>((r) => (r['usuario_id'] as num).toInt())
          .toList();
      final pessoasRows = await _supabase
          .from('pessoas')
          .select('id, nome, sobrenome')
          .inFilter('id', ids);
      final nomesPorId = <int, String>{
        for (final p in pessoasRows)
          (p['id'] as num).toInt(): '${p['nome'] ?? ''} ${p['sobrenome'] ?? ''}'
              .trim(),
      };

      return rows.map<Colaborador>((r) {
        final uid = (r['usuario_id'] as num).toInt();
        return Colaborador(
          usuarioId: uid,
          nome: nomesPorId[uid] ?? 'Familiar',
          papel:
              PapelColaborador.fromValor(r['papel'] as String?) ??
              PapelColaborador.leitor,
        );
      }).toList();
    } catch (e) {
      print('[PessoaRepo] listarColaboradoresDoConteudo() ERRO: $e');
      return [];
    }
  }

  /// Papel do usuário logado sobre um conteúdo que NÃO é dele (retorna null
  /// se não houver permissão concedida — quem chama deve checar "dono"
  /// separadamente comparando `usuario_id` do conteúdo).
  static Future<PapelColaborador?> obterMeuPapelNoConteudo(
    String tipoConteudo,
    int conteudoId,
  ) async {
    if (!isConfigured) return null;
    try {
      final rows = await _supabase
          .from('conteudo_colaboradores')
          .select('papel')
          .eq('tipo_conteudo', tipoConteudo)
          .eq('conteudo_id', conteudoId)
          .eq('usuario_id', usuarioId);
      if (rows.isEmpty) return null;
      return PapelColaborador.fromValor(rows.first['papel'] as String?);
    } catch (_) {
      return null;
    }
  }
}

const parentescos = [
  'Pai',
  'Mãe',
  'Avô',
  'Avó',
  'Bisavô',
  'Bisavó',
  'Irmão',
  'Irmã',
  'Filho',
  'Filha',
  'Tio',
  'Tia',
  'Primo',
  'Prima',
  'Amigo',
  'Outro',
];
