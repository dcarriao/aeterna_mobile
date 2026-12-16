import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase/supabase.dart';

import '../models/memoria.dart';
import '../models/memorial.dart';
import '../models/contribuicao.dart';
import '../models/pessoa.dart';
import '../models/memorial_biography_proposal.dart';
import 'push_notification_service.dart';
import 'storage_access_service.dart';

class SupabaseService {
  SupabaseService._();

  static final instance = SupabaseService._();

  static const _url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://zfpvfljmnlgsqiqdxmka.supabase.co',
  );
  static const _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const _bucketFotos = 'fotos';

  /// Limite cliente para vídeo de contribuição (Storage/API costuma rejeitar
  /// ~50MB com 413). Deixe margem abaixo do teto do bucket.
  static const int maxVideoContribuicaoBytes = 40 * 1024 * 1024;

  // ID de usuário dinâmico para isolamento de dados
  static int usuarioId = 2;

  bool get isConfigured => _anonKey.isNotEmpty;

  SupabaseClient get _client {
    if (!isConfigured) {
      throw const SupabaseConfigurationException();
    }
    // Use the repository client so every query shares the authenticated JWT
    // restored by the identity bridge instead of creating a second session.
    return PessoaRepository.supabaseClient;
  }

  static Future<void> initialize() async {
    final anonMasked = _anonKey.length > 8
        ? '${_anonKey.substring(0, 8)}...'
        : '(vazio)';
    print('[Supabase] Inicializando SupabaseService...');
    print('[Supabase] URL: $_url');
    print('[Supabase] ANON_KEY: $anonMasked');
    if (!instance.isConfigured) {
      print(
        '[Supabase] ALERTA: SUPABASE_ANON_KEY está vazia! O app funcionará em modo offline.',
      );
    }
    if (!instance.isConfigured) return;
    PessoaRepository.supabaseClient;
  }

  Future<List<Memoria>> listarMemorias() async {
    if (!isConfigured) return const [];

    final uid = PessoaRepository.usuarioId;
    final memoriaRows = await _client
        .from('memorias')
        .select(
          'id, titulo, conteudo, categoria, data_criacao, data_evento, usuario_id',
        )
        .eq('usuario_id', uid)
        .order('data_criacao', ascending: false);

    if (memoriaRows.isEmpty) return const [];

    final memoriaIds = memoriaRows.map<int>((row) => row['id'] as int).toList();
    final vinculoRows = await _client
        .from('memoria_fotos')
        .select('memoria_id, foto_id')
        .inFilter('memoria_id', memoriaIds);

    final fotoPorMemoria = <int, String>{};
    if (vinculoRows.isNotEmpty) {
      final fotoIds = vinculoRows
          .map<int>((row) => row['foto_id'] as int)
          .toSet()
          .toList();
      final fotoRows = await _client
          .from('fotos')
          .select('id, caminho_arquivo')
          .inFilter('id', fotoIds);
      final urlsPorFoto = <int, String>{
        for (final row in fotoRows)
          if (row['caminho_arquivo'] != null)
            row['id'] as int: row['caminho_arquivo'] as String,
      };

      for (final vinculo in vinculoRows) {
        final url = urlsPorFoto[vinculo['foto_id'] as int];
        if (url != null) {
          fotoPorMemoria.putIfAbsent(vinculo['memoria_id'] as int, () => url);
        }
      }
    }

    // S.9.4b (Item 3) — vídeos em lote: cards/timeline sabem que a
    // memória tem vídeo sem N+1.
    final videoPorMemoria = <int, String>{};
    final temVideoPorMemoria = <int>{};
    int totalFotos = 0;
    int totalVideos = 0;
    try {
      final vidVinculos = await _client
          .from('memoria_videos')
          .select('memoria_id, video_id')
          .inFilter('memoria_id', memoriaIds);
      if (vidVinculos.isNotEmpty) {
        // Marca memórias que têm vínculo (mesmo que depois o URL falte)
        for (final v in vidVinculos) {
          temVideoPorMemoria.add(v['memoria_id'] as int);
        }
        totalVideos = vidVinculos.length;
        final videoIds = vidVinculos
            .map<int>((r) => r['video_id'] as int)
            .toSet()
            .toList();
        final videoRows = await _client
            .from('videos')
            .select('id, caminho_arquivo')
            .inFilter('id', videoIds);
        final urlPorVideo = <int, String>{
          for (final r in videoRows)
            if (r['caminho_arquivo'] != null)
              r['id'] as int: r['caminho_arquivo'] as String,
        };
        for (final v in vidVinculos) {
          final url = urlPorVideo[v['video_id'] as int];
          if (url != null) {
            videoPorMemoria.putIfAbsent(v['memoria_id'] as int, () => url);
          }
        }
      }
      // S.9.4c — visibilidade: por que o bloco de vídeo não aparece no card
      // da home. Registra no painel de diagnóstico do Perfil.
      PushNotificationService.registrarDiagnostico(
        'videos lote: ${vidVinculos.length} vinculo(s), '
        '${videoPorMemoria.length} card(s) com vídeo',
      );
      // Log específico: Gol no Morumbi (memoria 52)
      if (temVideoPorMemoria.contains(52)) {
        final url52 = videoPorMemoria[52];
        print(
          '[HOME_MEDIA] memoria_id=52 titulo="Gol no Morumbi" '
          'tem_vinculo=true video_url=${url52 ?? "NULL"}',
        );
      } else {
        print(
          '[HOME_MEDIA] memoria_id=52 titulo="Gol no Morumbi" '
          'tem_vinculo=false (sem registro em memoria_videos)',
        );
      }
    } catch (e) {
      print('[SupabaseService] videos em lote ERRO: $e');
      PushNotificationService.registrarDiagnostico('videos lote ERRO: $e');
    }

    // Conta fotos para log
    totalFotos = vinculoRows.length;

    return memoriaRows.map<Memoria>((row) {
      final id = row['id'] as int;
      final fotoRaw = fotoPorMemoria[id];
      final videoRaw = videoPorMemoria[id];
      final fotoUrl = PessoaRepository.resolverUrlFoto(fotoRaw) ?? fotoRaw;
      final videoUrl = PessoaRepository.resolverUrlFoto(videoRaw) ?? videoRaw;
      final temVideo = temVideoPorMemoria.contains(id);
      print(
        '[HOME_MEDIA] memoria_id=$id '
        'titulo="${row['titulo']}" '
        'fotos=${fotoUrl != null ? 1 : 0} '
        'videos=${temVideo ? 1 : 0} '
        'video_url=${videoUrl ?? "NULL"} '
        'thumbnail=NULL '
        'renderer=${fotoUrl != null ? "foto" : (temVideo ? "video" : "sem_midia")}',
      );
      return Memoria.fromMap(
        row,
        fotoUrl: fotoUrl,
        videoUrl: videoUrl,
        temVideo: temVideo,
        // Dono real = memorias.usuario_id (necessário p/ moderar
        // contribuições pendentes — sem isso _souDono ficava sempre false).
        donoUsuarioId: (row['usuario_id'] as num?)?.toInt() ?? uid,
      );
    }).toList();
  }

  /// Retorna as memórias formalmente associadas ao Memorial.
  ///
  /// A coluna legada `memorias.memorial_id` é incluída para compatibilidade,
  /// sem ser alterada nem usada como substituta da associação N:N.
  Future<Set<int>> listarIdsMemoriasDoMemorial(int memorialId) async {
    if (!isConfigured) return <int>{};

    final ids = <int>{};
    final associacoes = await _client
        .from('memoria_memoriais')
        .select('memoria_id')
        .eq('memorial_id', memorialId);
    ids.addAll(
      associacoes.map<int>((row) => (row['memoria_id'] as num).toInt()),
    );

    // A leitura da coluna legada respeita as políticas da própria memória.
    final legadas = await _client
        .from('memorias')
        .select('id')
        .eq('memorial_id', memorialId);
    ids.addAll(legadas.map<int>((row) => (row['id'] as num).toInt()));

    // Leitura compatível com memórias antigas: a participação formal de uma
    // pessoa vinculada ao Memorial também integra suas lembranças, sem criar
    // vínculo novo nem ampliar permissões.
    final pessoasVinculadas = await _client
        .from('memorial_pessoas')
        .select('pessoa_id')
        .eq('memorial_id', memorialId);
    final pessoaIds = pessoasVinculadas
        .map<int>((row) => (row['pessoa_id'] as num).toInt())
        .toSet()
        .toList();
    if (pessoaIds.isNotEmpty) {
      final participacoes = await _client
          .from('conteudo_permissoes')
          .select('conteudo_id')
          .eq('tipo_conteudo', 'memoria')
          .eq('papel', 'participante')
          .inFilter('pessoa_id', pessoaIds);
      ids.addAll(
        participacoes.map<int>((row) => (row['conteudo_id'] as num).toInt()),
      );
    }
    return ids;
  }

  Future<void> associarMemoriaAoMemorial({
    required int memoriaId,
    required int memorialId,
  }) async {
    if (!isConfigured) return;
    await _client.rpc(
      'associar_memoria_memorial',
      params: {'p_memoria_id': memoriaId, 'p_memorial_id': memorialId},
    );
  }

  Future<void> desassociarMemoriaDoMemorial({
    required int memoriaId,
    required int memorialId,
  }) async {
    if (!isConfigured) return;
    await _client.rpc(
      'desassociar_memoria_memorial',
      params: {'p_memoria_id': memoriaId, 'p_memorial_id': memorialId},
    );
  }

  /// Busca memórias que OUTRAS contas compartilharam com o usuário logado.
  ///
  /// [vinculos] é o mapa `memoriaId -> {usuario_id, nome}` retornado por
  /// `PessoaRepository.listarMemoriasCompartilhadasComigo()`. Essas
  /// memórias podem pertencer a qualquer `usuario_id`, por isso a busca
  /// NÃO filtra por `usuario_id == usuarioId` (Bug 1).
  Future<List<Memoria>> listarMemoriasRecebidas(
    Map<int, Map<String, dynamic>> vinculos,
  ) async {
    if (!isConfigured || vinculos.isEmpty) return const [];

    int asInt(dynamic v) => (v as num).toInt();

    final ids = vinculos.keys.toList();
    final memoriaRows = await _client
        .from('memorias')
        .select(
          'id, titulo, conteudo, categoria, data_criacao, data_evento, usuario_id',
        )
        .inFilter('id', ids)
        .order('data_criacao', ascending: false);

    if (memoriaRows.isEmpty) return const [];

    final memoriaIds = memoriaRows.map<int>((row) => asInt(row['id'])).toList();

    final fotoPorMemoria = <int, String>{};
    try {
      final vinculoFotoRows = await _client
          .from('memoria_fotos')
          .select('memoria_id, foto_id')
          .inFilter('memoria_id', memoriaIds);

      if (vinculoFotoRows.isNotEmpty) {
        final fotoIds = vinculoFotoRows
            .map<int>((row) => asInt(row['foto_id']))
            .toSet()
            .toList();
        final fotoRows = await _client
            .from('fotos')
            .select('id, caminho_arquivo')
            .inFilter('id', fotoIds);
        final urlsPorFoto = <int, String>{
          for (final row in fotoRows)
            if (row['caminho_arquivo'] != null)
              asInt(row['id']): row['caminho_arquivo'] as String,
        };
        for (final vinculo in vinculoFotoRows) {
          final url = urlsPorFoto[asInt(vinculo['foto_id'])];
          if (url != null) {
            fotoPorMemoria.putIfAbsent(asInt(vinculo['memoria_id']), () => url);
          }
        }
      }
    } catch (e) {
      print('[SupabaseService] fotos recebidas ERRO: $e');
    }

    final videoPorMemoria = <int, String>{};
    final temVideoPorMemoria = <int>{};
    try {
      final vidVinculos = await _client
          .from('memoria_videos')
          .select('memoria_id, video_id')
          .inFilter('memoria_id', memoriaIds);
      if (vidVinculos.isNotEmpty) {
        for (final v in vidVinculos) {
          temVideoPorMemoria.add(asInt(v['memoria_id']));
        }
        final videoIds = vidVinculos
            .map<int>((r) => asInt(r['video_id']))
            .toSet()
            .toList();
        final videoRows = await _client
            .from('videos')
            .select('id, caminho_arquivo')
            .inFilter('id', videoIds);
        final urlPorVideo = <int, String>{
          for (final r in videoRows)
            if (r['caminho_arquivo'] != null)
              asInt(r['id']): r['caminho_arquivo'] as String,
        };
        for (final v in vidVinculos) {
          final url = urlPorVideo[asInt(v['video_id'])];
          if (url != null) {
            videoPorMemoria.putIfAbsent(asInt(v['memoria_id']), () => url);
          }
        }
      }
    } catch (e) {
      print('[SupabaseService] videos recebidas ERRO: $e');
    }

    return memoriaRows.map<Memoria>((row) {
      final id = asInt(row['id']);
      final info = vinculos[id];
      final videoRaw = videoPorMemoria[id];
      final fotoRaw = fotoPorMemoria[id];
      final videoUrl = PessoaRepository.resolverUrlFoto(videoRaw) ?? videoRaw;
      final fotoUrl = PessoaRepository.resolverUrlFoto(fotoRaw) ?? fotoRaw;
      final temVideo = temVideoPorMemoria.contains(id);
      final tipoPreview = fotoUrl != null
          ? 'foto'
          : (temVideo && videoUrl != null)
          ? 'video'
          : (temVideo ? 'video_sem_url' : 'nenhum');
      final preview = fotoUrl ?? videoUrl;
      print(
        '[SHARED_MEDIA] memoria_id=$id '
        'compartilhada_por=${info?['usuario_id'] ?? '?'} '
        'fotos=${fotoUrl != null ? 1 : 0} '
        'videos=${temVideo ? 1 : 0} '
        'preview=${preview ?? "NULL"} '
        'tipo_preview=$tipoPreview '
        'erro=${(temVideo && videoUrl == null) ? "video_sem_url" : "null"}',
      );
      return Memoria.fromMap(
        row,
        fotoUrl: fotoUrl,
        videoUrl: videoUrl,
        temVideo: temVideo,
        donoUsuarioId: info?['usuario_id'] is num
            ? (info?['usuario_id'] as num).toInt()
            : info?['usuario_id'] as int?,
        compartilhadaPorNome: info?['nome'] as String?,
      );
    }).toList();
  }

  Future<Memoria> salvarMemoriaComFoto(MemoriaRascunho rascunho) async {
    if (!isConfigured) {
      return Memoria(
        titulo: rascunho.titulo,
        contexto: rascunho.contexto,
        categoria: rascunho.categoria,
        criadaEm: DateTime.now(),
        foto: rascunho.foto,
      );
    }

    final agora = DateTime.now();
    int? memoriaId;
    int? fotoId;
    String? caminhoStorage;

    try {
      final memoria = await _client
          .from('memorias')
          .insert({
            'usuario_id': usuarioId,
            'categoria': rascunho.categoria,
            'titulo': rascunho.titulo,
            'conteudo': rascunho.contexto,
            'origem': 'app_mobile',
            'data_criacao': agora.toIso8601String(),
          })
          .select('id')
          .single();
      memoriaId = memoria['id'] as int;

      String? publicUrl;
      if (rascunho.foto != null) {
        caminhoStorage = _criarCaminhoArquivo(
          agora,
          rascunho.nomeArquivo ?? 'foto.jpg',
        );
        await _uploadFoto(
          caminho: caminhoStorage,
          bytes: rascunho.foto!,
          nomeArquivo: rascunho.nomeArquivo,
        );
        publicUrl = StorageAccessService.normalizePath(caminhoStorage);

        final foto = await _client
            .from('fotos')
            .insert({
              'usuario_id': usuarioId,
              'titulo': rascunho.titulo,
              'descricao': rascunho.contexto,
              'categoria': rascunho.categoria,
              'caminho_arquivo': publicUrl,
              'data_criacao': agora.toIso8601String(),
            })
            .select('id')
            .single();
        fotoId = foto['id'] as int;

        await _client.from('memoria_fotos').insert({
          'memoria_id': memoriaId,
          'foto_id': fotoId,
        });
      }

      return Memoria(
        id: memoriaId,
        titulo: rascunho.titulo,
        contexto: rascunho.contexto,
        categoria: rascunho.categoria,
        criadaEm: agora,
        foto: rascunho.foto,
        fotoUrl: publicUrl,
      );
    } catch (_) {
      await _rollback(
        memoriaId: memoriaId,
        fotoId: fotoId,
        caminhoStorage: caminhoStorage,
      );
      rethrow;
    }
  }

  Future<void> _uploadFoto({
    required String caminho,
    required Uint8List bytes,
    String? nomeArquivo,
  }) async {
    await _uploadComQuota(
      caminho: caminho,
      bytes: bytes,
      contentType: _contentType(nomeArquivo),
      upsert: false,
    );
  }

  Future<void> _uploadComQuota({
    required String caminho,
    required Uint8List bytes,
    required String contentType,
    bool upsert = false,
  }) async {
    final reservation = await _client.rpc(
      'billing_reserve_storage',
      params: {
        'p_idempotency_key': 'storage:$caminho',
        'p_bucket_id': _bucketFotos,
        'p_object_path': caminho,
        'p_reserved_bytes': bytes.length,
      },
    );
    final reservationId = (reservation['id'] as num).toInt();
    try {
      await _client.storage
          .from(_bucketFotos)
          .uploadBinary(
            caminho,
            bytes,
            fileOptions: FileOptions(contentType: contentType, upsert: upsert),
          );
      await _client.rpc(
        'billing_confirm_storage',
        params: {
          'p_reservation_id': reservationId,
          'p_actual_bytes': bytes.length,
          'p_content_type': contentType,
        },
      );
    } catch (_) {
      try {
        await _client.rpc(
          'billing_release_storage',
          params: {'p_reservation_id': reservationId},
        );
      } catch (_) {}
      rethrow;
    }
  }

  String _criarCaminhoArquivo(DateTime data, String nomeOriginal) {
    final nomeSeguro = nomeOriginal.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._-]'),
      '_',
    );
    return 'usuario_$usuarioId/app_mobile/'
        '${data.microsecondsSinceEpoch}_$nomeSeguro';
  }

  String _contentType(String? nomeArquivo) {
    final nome = nomeArquivo?.toLowerCase() ?? '';
    if (nome.endsWith('.png')) return 'image/png';
    if (nome.endsWith('.webp')) return 'image/webp';
    if (nome.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }

  Future<void> _rollback({
    int? memoriaId,
    int? fotoId,
    String? caminhoStorage,
  }) async {
    try {
      if (memoriaId != null && fotoId != null) {
        await _client
            .from('memoria_fotos')
            .delete()
            .eq('memoria_id', memoriaId)
            .eq('foto_id', fotoId);
      }
      if (fotoId != null) {
        await _client.from('fotos').delete().eq('id', fotoId);
      }
      if (memoriaId != null) {
        await _client.from('memorias').delete().eq('id', memoriaId);
      }
      if (caminhoStorage != null) {
        await _client.storage.from(_bucketFotos).remove([caminhoStorage]);
      }
    } catch (_) {
      // Mantém o erro original; políticas RLS podem impedir a limpeza.
    }
  }

  // ── MEMORIAIS (Supabase) ──

  Future<List<Memorial>> listarMemoriais() async {
    if (!isConfigured) return const [];
    final uid = PessoaRepository.usuarioId;
    try {
      final rows = await _client
          .from('memoriais')
          .select('*')
          .eq('usuario_id', uid)
          .order('criado_em', ascending: false);
      return rows
          .map<Memorial>((row) => _memorialComFotoResolvida(row))
          .toList();
    } catch (e) {
      print('Erro ao listar memoriais: $e');
      return const [];
    }
  }

  /// Busca um memorial por id (sem filtrar dono). RLS anon select libera a
  /// linha; a UI só chama quando o usuário já tem vínculo (mapa / colaborativo).
  Future<Memorial?> obterMemorialPorId(int id) async {
    if (!isConfigured) return null;
    try {
      final rows = await _client
          .from('memoriais')
          .select(
            'id, nome, parentesco, data_nascimento, data_falecimento, '
            'biografia, foto_perfil, usuario_id, criado_em',
          )
          .eq('id', id)
          .limit(1);
      if (rows.isEmpty) return null;
      return _memorialComFotoResolvida(rows.first);
    } catch (e) {
      print('Erro ao obter memorial $id: $e');
      return null;
    }
  }

  Memorial _memorialComFotoResolvida(Map<String, dynamic> row) {
    final m = Memorial.fromMap(row);
    final url = PessoaRepository.resolverUrlFoto(m.fotoUrl);
    if (url == m.fotoUrl) return m;
    return Memorial(
      id: m.id,
      nome: m.nome,
      parentesco: m.parentesco,
      dataNascimento: m.dataNascimento,
      dataFalecimento: m.dataFalecimento,
      biografia: m.biografia,
      fotoUrl: url,
      fotoBytes: m.fotoBytes,
      pessoaId: m.pessoaId,
      usuarioId: m.usuarioId,
      createdAt: m.createdAt,
    );
  }

  /// S.9.3.2 — ids de memoriais vinculados a pets (para separar a lista).
  Future<Set<int>> listarMemorialIdsDePets() async {
    if (!isConfigured) return {};
    try {
      final pets = await _client.from('pessoas').select('id').eq('tipo', 'pet');
      final petIds = [for (final r in pets) (r['id'] as num).toInt()];
      if (petIds.isEmpty) return {};
      final rows = await _client
          .from('memorial_pessoas')
          .select('memorial_id')
          .inFilter('pessoa_id', petIds);
      return {
        for (final r in rows)
          if (r['memorial_id'] != null) (r['memorial_id'] as num).toInt(),
      };
    } catch (e) {
      print('Erro ao listar memoriais de pets: $e');
      return {};
    }
  }

  Future<Memorial> salvarMemorial(Memorial memorial) async {
    if (!isConfigured) return memorial;
    final agora = DateTime.now();
    String? publicUrl = memorial.fotoUrl;

    if (memorial.fotoBytes != null) {
      final caminhoStorage = _criarCaminhoArquivo(
        agora,
        'memorial_${agora.millisecondsSinceEpoch}.jpg',
      );
      await _uploadFoto(
        caminho: caminhoStorage,
        bytes: memorial.fotoBytes!,
        nomeArquivo: 'foto.jpg',
      );
      publicUrl = StorageAccessService.normalizePath(caminhoStorage);
    }

    final data = memorial.toMap();
    if (publicUrl != null) {
      data['foto_perfil'] = publicUrl;
    }

    final row = await _client
        .from('memoriais')
        .insert(data)
        .select(
          'id, nome, parentesco, data_nascimento, data_falecimento, biografia, foto_perfil, usuario_id, criado_em',
        )
        .single();

    final salvo = _memorialComFotoResolvida(row);
    if (salvo.id != null &&
        salvo.fotoUrl != null &&
        salvo.fotoUrl!.isNotEmpty) {
      await PessoaRepository.sincronizarFotoMemorialNaPessoa(
        memorialId: salvo.id!,
        fotoUrl: salvo.fotoUrl!,
      );
    }
    return salvo;
  }

  /// Permite que dono OU colaborador com papel `editor` altere a biografia
  /// (requisito 8 da sprint de colaboração — memorial não pode ser só
  /// leitura).
  Future<void> atualizarBiografiaMemorial(int id, String biografia) async {
    if (!isConfigured) return;
    await _client
        .from('memoriais')
        .update({'biografia': biografia})
        .eq('id', id);
  }

  /// Conversa compartilhada do Curador IA do memorial (`memoriais.conversa_curador`).
  /// Chave = memorial_id — qualquer colaborador lê/enriquece o mesmo histórico.
  /// Formato JSON: lista de `{role, content, usuario_id?}`.
  Future<List<Map<String, String>>> carregarConversaCuradorMemorial(
    int memorialId,
  ) async {
    if (!isConfigured) return const [];
    try {
      final row = await _client
          .from('memoriais')
          .select('conversa_curador')
          .eq('id', memorialId)
          .maybeSingle();
      final raw = row?['conversa_curador'] as String?;
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <Map<String, String>>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final role = '${item['role'] ?? ''}'.trim();
        final content = '${item['content'] ?? item['conteudo'] ?? ''}'.trim();
        if (role.isEmpty || content.isEmpty) continue;
        final msg = <String, String>{'role': role, 'content': content};
        final uid = item['usuario_id'];
        if (uid != null) msg['usuario_id'] = '$uid';
        final nome = item['usuario_nome'];
        if (nome != null && '$nome'.trim().isNotEmpty) {
          msg['usuario_nome'] = '$nome'.trim();
        }
        out.add(msg);
      }
      return out;
    } catch (e) {
      print('Erro ao carregar conversa_curador memorial $memorialId: $e');
      return const [];
    }
  }

  /// Recupera os dois contratos históricos sem mesclar suas origens.
  /// O RPC aplica a permissão do memorial e só retorna sessões modernas do
  /// participante autenticado.
  Future<Map<String, dynamic>> carregarHistoricoCuradorMemorial(
    int memorialId,
  ) async {
    if (!isConfigured) {
      return const {'version': 1, 'legacy': [], 'modern_sessions': []};
    }
    try {
      final data = await _client.rpc(
        'curator_memorial_history_bundle',
        params: {'p_memorial_id': memorialId},
      );
      if (data is Map) return Map<String, dynamic>.from(data);
    } catch (e) {
      print('Erro ao carregar bundle histórico memorial $memorialId: $e');
    }
    return const {'version': 1, 'legacy': [], 'modern_sessions': []};
  }

  Future<List<Map<String, dynamic>>> listarHistoricoCuradorPendente(
    int memorialId, {
    int limite = 20,
  }) async {
    if (!isConfigured) return const [];
    try {
      final data = await _client.rpc(
        'curator_memorial_history_pending',
        params: {'p_memorial_id': memorialId, 'p_limit': limite},
      );
      if (data is List) {
        return data
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
    } catch (e) {
      print('Erro ao listar histórico pendente do memorial $memorialId: $e');
    }
    return const [];
  }

  Future<Map<String, dynamic>?> obterItemHistoricoCurador(
    int memorialId,
    String sourceKey,
  ) async {
    if (!isConfigured || sourceKey.trim().isEmpty) return null;
    try {
      final data = await _client.rpc(
        'curator_memorial_history_item',
        params: {'p_memorial_id': memorialId, 'p_source_key': sourceKey},
      );
      if (data is Map) return Map<String, dynamic>.from(data);
    } catch (e) {
      print('Erro ao obter item histórico do memorial $memorialId: $e');
    }
    return null;
  }

  /// Persiste o histórico compartilhado do Curador no memorial (não por usuário).
  Future<void> salvarConversaCuradorMemorial(
    int memorialId,
    List<Map<String, String>> conversa,
  ) async {
    if (!isConfigured) return;
    try {
      final payload = conversa
          .map(
            (m) => {
              'role': m['role'] ?? 'user',
              'content': m['content'] ?? '',
              if (m['usuario_id'] != null && m['usuario_id']!.isNotEmpty)
                'usuario_id': int.tryParse(m['usuario_id']!) ?? m['usuario_id'],
              if (m['usuario_nome'] != null && m['usuario_nome']!.isNotEmpty)
                'usuario_nome': m['usuario_nome'],
            },
          )
          .toList();
      await _client
          .from('memoriais')
          .update({
            'conversa_curador': jsonEncode(payload),
            'curador_etapa': 'chat',
          })
          .eq('id', memorialId);
    } catch (e) {
      print('Erro ao salvar conversa_curador memorial $memorialId: $e');
    }
  }

  Future<void> excluirMemorial(int id) async {
    if (!isConfigured) return;
    try {
      await _client.from('memorial_pessoas').delete().eq('memorial_id', id);
    } catch (_) {}
    final contribuicoes = await _client
        .from('contribuicoes')
        .select('arquivo_url, audio_url')
        .eq('memorial_id', id);
    for (final row in contribuicoes) {
      for (final key in const ['arquivo_url', 'audio_url']) {
        final path = row[key] as String?;
        if (path != null && path.isNotEmpty) {
          await _removerObjetoStorage(path);
        }
      }
    }
    await _client.from('contribuicoes').delete().eq('memorial_id', id);
    try {
      await _client
          .from('conteudo_colaboradores')
          .delete()
          .eq('tipo_conteudo', 'memorial')
          .eq('conteudo_id', id);
    } catch (_) {}
    try {
      await _client.from('memoriais').delete().eq('id', id);
    } catch (_) {}
  }

  Future<void> _removerObjetoStorage(String caminho) async {
    final path = StorageAccessService.normalizePath(caminho);
    if (path.isEmpty) return;
    await _client.storage.from(_bucketFotos).remove([path]);
    await _client.rpc(
      'billing_delete_storage',
      params: {'p_bucket_id': _bucketFotos, 'p_object_path': path},
    );
  }

  static const _colunasContribuicao =
      'id, memorial_id, tipo_conteudo, conteudo_id, usuario_dono_id, '
      'usuario_contribuidor_email, usuario_contribuidor_nome, '
      'tipo_contribuicao, texto, arquivo_url, audio_url, status, criado_em, '
      'avaliado_em, avaliado_por';

  /// Memoriais em que o usuário logado NÃO é dono, mas tem acesso de
  /// visualização ou colaboração. Duas fontes:
  ///   1) `conteudo_colaboradores` — colaboradores explícitos (editor/colaborador/leitor)
  ///   2) `memorial_pessoas` — pessoas vinculadas ao memorial (visualização)
  /// Complementa `listarMemoriais()` (que só traz os próprios).
  Future<List<Memorial>> listarMemoriaisColaborativos() async {
    if (!isConfigured) return const [];
    // Fonte de verdade da sessão (evita drift com static legado = 2).
    final uid = PessoaRepository.usuarioId;
    try {
      final ids = <int>{};

      // 1) Permissões explícitas via conteudo_colaboradores
      final vinculos = await _client
          .from('conteudo_colaboradores')
          .select('conteudo_id')
          .eq('tipo_conteudo', 'memorial')
          .eq('usuario_id', uid);
      for (final r in vinculos) {
        ids.add((r['conteudo_id'] as num).toInt());
      }

      // 2) Memoriais compartilhados via memorial_pessoas (visualização)
      final vinculosMp = await _client
          .from('memorial_pessoas')
          .select('memorial_id')
          .eq('pessoa_id', uid);
      for (final r in vinculosMp) {
        ids.add((r['memorial_id'] as num).toInt());
      }

      if (ids.isEmpty) return const [];

      final rows = await _client
          .from('memoriais')
          .select(
            'id, nome, parentesco, data_nascimento, data_falecimento, biografia, foto_perfil, usuario_id, criado_em',
          )
          .inFilter('id', ids.toList())
          .neq('usuario_id', uid)
          .order('criado_em', ascending: false);
      return rows
          .map<Memorial>((row) => _memorialComFotoResolvida(row))
          .toList();
    } catch (e) {
      print('Erro ao listar memoriais colaborativos: $e');
      return const [];
    }
  }

  // ── CONTRIBUIÇÕES (Supabase) ──

  Future<List<Contribuicao>> listarContribuicoes(
    int memorialId, {
    bool apenasAprovadas = false,
  }) async {
    if (!isConfigured) return const [];
    try {
      var query = _client
          .from('contribuicoes')
          .select(_colunasContribuicao)
          .eq('memorial_id', memorialId);

      if (apenasAprovadas) {
        query = query.eq('status', 'aprovado');
      }

      final rows = await query.order('criado_em', ascending: false);
      return rows
          .map<Contribuicao>((row) => Contribuicao.fromMap(row))
          .toList();
    } catch (e) {
      print('Erro ao listar contribuicoes: $e');
      return const [];
    }
  }

  /// Lista TODAS as contribuições de uma MEMÓRIA (Sprint G).
  /// Diferente de [listarContribuicoes], que filtra por `memorial_id`,
  /// esta consulta usa a FK polimórfica (`tipo_conteudo='memoria'` +
  /// `conteudo_id=memoriaId`) — o schema real já permite isso desde a
  /// sprint anterior; só não tinha UI que o usasse.
  Future<List<Contribuicao>> listarContribuicoesDaMemoria(
    int memoriaId, {
    bool apenasAprovadas = false,
  }) async {
    if (!isConfigured) return const [];
    try {
      var query = _client
          .from('contribuicoes')
          .select(_colunasContribuicao)
          .eq('tipo_conteudo', 'memoria')
          .eq('conteudo_id', memoriaId);

      if (apenasAprovadas) {
        query = query.eq('status', 'aprovado');
      }

      final rows = await query.order('criado_em', ascending: true);
      return rows
          .map<Contribuicao>((row) => Contribuicao.fromMap(row))
          .toList();
    } catch (e) {
      print('Erro ao listar contribuicoes da memoria: $e');
      return const [];
    }
  }

  /// Lê a flag `aprovacao_obrigatoria` de uma memória (Sprint G).
  /// Default: TRUE (preserva o comportamento conservador — se a coluna
  /// ainda não existe no banco, devolve true e o app mostra o caminho
  /// de aprovação obrigatória).
  Future<bool> memoriaExigeAprovacao(int memoriaId) async {
    if (!isConfigured) return true;
    try {
      final rows = await _client
          .from('memorias')
          .select('aprovacao_obrigatoria')
          .eq('id', memoriaId)
          .limit(1);
      if (rows.isEmpty) return true;
      final v = rows.first['aprovacao_obrigatoria'];
      return v is bool ? v : true;
    } catch (_) {
      return true;
    }
  }

  Future<Contribuicao> salvarContribuicao(Contribuicao contribuicao) async {
    if (!isConfigured) return contribuicao;
    final agora = DateTime.now();
    String? arquivoPublicUrl = contribuicao.arquivoUrl;
    String? audioPublicUrl = contribuicao.audioUrl;

    if (contribuicao.fotoBytes != null) {
      final caminhoStorage = _criarCaminhoArquivo(
        agora,
        'contrib_foto_${agora.millisecondsSinceEpoch}.jpg',
      );
      await _uploadFoto(
        caminho: caminhoStorage,
        bytes: contribuicao.fotoBytes!,
        nomeArquivo: 'foto.jpg',
      );
      arquivoPublicUrl = StorageAccessService.normalizePath(caminhoStorage);
    } else if (contribuicao.videoBytes != null) {
      final bytes = contribuicao.videoBytes!;
      if (bytes.lengthInBytes > maxVideoContribuicaoBytes) {
        final mb = (bytes.lengthInBytes / (1024 * 1024)).toStringAsFixed(1);
        throw StateError(
          'Vídeo muito grande ($mb MB). O limite é '
          '${maxVideoContribuicaoBytes ~/ (1024 * 1024)} MB. '
          'Escolha um vídeo mais curto ou comprima antes de enviar.',
        );
      }
      final caminhoStorage = _criarCaminhoArquivo(
        agora,
        'contrib_video_${agora.millisecondsSinceEpoch}.mp4',
      );
      try {
        await _uploadComQuota(
          caminho: caminhoStorage,
          bytes: bytes,
          contentType: 'video/mp4',
          upsert: true,
        );
      } on StorageException catch (e) {
        final code = e.statusCode ?? '';
        if (code == '413' ||
            e.message.toLowerCase().contains('payload') ||
            e.message.toLowerCase().contains('too large') ||
            e.message.toLowerCase().contains('maximum')) {
          throw StateError(
            'O servidor recusou o vídeo (arquivo grande demais). '
            'Use um vídeo de até ${maxVideoContribuicaoBytes ~/ (1024 * 1024)} MB '
            'ou mais curto.',
          );
        }
        rethrow;
      }
      arquivoPublicUrl = StorageAccessService.normalizePath(caminhoStorage);
    } else if (contribuicao.audioBytes != null) {
      final caminhoStorage = _criarCaminhoArquivo(
        agora,
        'contrib_audio_${agora.millisecondsSinceEpoch}.m4a',
      );
      await _uploadComQuota(
        caminho: caminhoStorage,
        bytes: contribuicao.audioBytes!,
        contentType: 'audio/m4a',
      );
      audioPublicUrl = StorageAccessService.normalizePath(caminhoStorage);
    }

    final data = contribuicao.toMap();
    if (arquivoPublicUrl != null) data['arquivo_url'] = arquivoPublicUrl;
    if (audioPublicUrl != null) data['audio_url'] = audioPublicUrl;

    final row = await _client
        .from('contribuicoes')
        .insert(data)
        .select(_colunasContribuicao)
        .single();

    return Contribuicao.fromMap(row);
  }

  /// Aprova ou rejeita uma contribuição. Diferente do comportamento antigo
  /// (que APAGAVA a contribuição ao rejeitar), agora usamos `status` para
  /// preservar o histórico (soft-reject), consistente com o schema real
  /// (`status` in ('pendente','aprovado','rejeitado')).
  Future<void> moderarContribuicao(
    int id,
    bool aprovado, {
    int? avaliadoPor,
  }) async {
    if (!isConfigured) return;
    try {
      await _client
          .from('contribuicoes')
          .update({
            'status': aprovado ? 'aprovado' : 'rejeitado',
            'avaliado_em': DateTime.now().toIso8601String(),
            if (avaliadoPor != null) 'avaliado_por': avaliadoPor,
          })
          .eq('id', id);
    } catch (e) {
      print('Erro ao moderar contribuicao: $e');
    }
  }

  Future<List<MemorialBiographyProposal>> listarPropostasBiografia(
    int memorialId,
  ) async {
    if (!isConfigured) return const [];
    final rows = await _client
        .from('memorial_biography_proposals')
        .select('*')
        .eq('memorial_id', memorialId)
        .order('criado_em', ascending: false);
    return rows
        .map<MemorialBiographyProposal>(
          (row) => MemorialBiographyProposal.fromMap(row),
        )
        .toList();
  }

  Future<String?> obterBiografiaMemorial(int memorialId) async {
    final rows = await _client
        .from('memoriais')
        .select('biografia')
        .eq('id', memorialId)
        .limit(1);
    if (rows.isEmpty) return null;
    return rows.first['biografia'] as String?;
  }

  Future<MemorialBiographyProposal> criarPropostaBiografia({
    required int memorialId,
    required String biografia,
    String? evidencias,
    List<String> fontes = const [],
    List<String> perguntasComplementares = const [],
    List<String> lacunas = const [],
    List<String> duplicidades = const [],
    List<String> contradicoes = const [],
  }) async {
    final row = await _client
        .from('memorial_biography_proposals')
        .insert({
          'memorial_id': memorialId,
          'proposto_por': PessoaRepository.usuarioId,
          'proposta_tipo': 'conhecimento',
          'biografia_proposta': biografia.trim(),
          'evidencias': evidencias,
          'fontes': fontes,
          'perguntas_complementares': perguntasComplementares,
          'lacunas': lacunas,
          'duplicidades': duplicidades,
          'contradicoes': contradicoes,
        })
        .select('*')
        .single();
    return MemorialBiographyProposal.fromMap(row);
  }

  Future<void> aprovarPropostaBiografia(int propostaId) async {
    await _client.rpc(
      'aprovar_proposta_biografia',
      params: {'p_proposta_id': propostaId},
    );
  }

  Future<void> publicarPropostaBiografia(int propostaId) async {
    await _client.rpc(
      'publicar_proposta_biografia',
      params: {'p_proposta_id': propostaId},
    );
  }

  Future<void> rejeitarPropostaBiografia(
    int propostaId, {
    String? motivo,
  }) async {
    await _client.rpc(
      'rejeitar_proposta_biografia',
      params: {'p_proposta_id': propostaId, 'p_motivo': motivo},
    );
  }

  Future<void> reverterPropostaBiografia(int propostaId) async {
    await _client.rpc(
      'reverter_proposta_biografia',
      params: {'p_proposta_id': propostaId},
    );
  }

  Future<void> editarPropostaBiografia(
    int propostaId,
    String texto, {
    String? observacao,
  }) async {
    await _client.rpc(
      'editar_proposta_biografia',
      params: {
        'p_proposta_id': propostaId,
        'p_texto': texto,
        'p_observacao': observacao,
      },
    );
  }

  Future<void> solicitarEsclarecimentoProposta(
    int propostaId,
    String mensagem,
  ) async {
    await _client.rpc(
      'solicitar_esclarecimento_proposta',
      params: {'p_proposta_id': propostaId, 'p_mensagem': mensagem},
    );
  }

  Future<void> responderEsclarecimentoProposta(
    int propostaId,
    String resposta,
  ) async {
    await _client.rpc(
      'responder_esclarecimento_proposta',
      params: {'p_proposta_id': propostaId, 'p_resposta': resposta},
    );
  }

  Future<List<Map<String, dynamic>>> listarHistoricoProposta(
    int propostaId,
  ) async {
    final rows = await _client
        .from('memorial_biography_proposal_revisions')
        .select('*')
        .eq('proposta_id', propostaId)
        .order('criado_em', ascending: false);
    return rows.cast<Map<String, dynamic>>();
  }
}

class SupabaseConfigurationException implements Exception {
  const SupabaseConfigurationException();

  @override
  String toString() => 'SUPABASE_ANON_KEY não configurada.';
}
