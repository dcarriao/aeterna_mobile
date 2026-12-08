# 02 — Inventário de conteúdos e Storage

Schema: dump AGENTS.md + código `lib/` + SQL `supabase/`. Sem listagem live de `storage.objects`.

---

## Catálogo de tipos que ocupam (ou podem ocupar) armazenamento

### A. Foto de memória

```text
tipo de conteúdo: foto vinculada a memória
tabela: fotos + memoria_fotos
coluna de referência: fotos.caminho_arquivo (URL pública ou path)
bucket: fotos
padrão do caminho: usuario_<id>/app_mobile/<epoch>_<nome>
proprietário lógico: fotos.usuario_id (= uploader / autor)
autor: mesmo
usuários com acesso: dono + papel compartilhado/participante (DB); Storage público via getPublicUrl
tamanho armazenado?: NÃO nos inserts principais
mime type armazenado?: só no FileOptions do upload (não coluna dedicada em fotos)
hash armazenado?: NÃO
arquivo original?: sim (bytes enviados)
derivações geradas?: NÃO no servidor (thumbnails de galeria = device / video_player client)
thumbnail?: DetectedMoment.capa é Uint8List local, não Storage
pode estar órfão?: SIM — delete DB sem storage.remove na exclusão normal
pode ser compartilhado?: SIM (referência, não cópia)
há duplicação física?: NÃO no fluxo de compartilhamento
fluxo de exclusão atual: removerFotosDaMemoria / excluirMemoriaCompleta — apaga memoria_fotos + fotos; Storage geralmente permanece
Confiança: ALTA
```

### B. Vídeo de memória

```text
tipo: vídeo de memória
tabela: videos + memoria_videos
coluna: videos.caminho_arquivo
bucket: fotos (mesmo bucket — não há bucket "videos" no código)
caminho: usuario_<id>/app_mobile/<epoch>_<nome>
proprietário: videos.usuario_id
tamanho?: NÃO gravado
mime: contentType video/mp4 no upload
órfão?: SIM (mesma assimetria delete)
compartilhado?: referência via memória
duplicação física?: NÃO
exclusão: removerVideosDaMemoria — DB only
Confiança: ALTA
Evidência: PessoaRepository.uploadVideoMemoria
```

### C. Foto de perfil (usuário logado)

```text
tipo: avatar do usuário
tabela: pessoas.foto_perfil
bucket: fotos
caminho: usuario_<id>/app_mobile/perfil_<epoch>_<nome>
proprietário: pessoas.id = usuarioId
upload: uploadFotoPerfil → uploadFoto + UPDATE pessoas
órfão ao trocar foto?: PROVÁVEL (URL antiga não removida do Storage) — Confiança MÉDIA
tamanho?: NÃO
Evidência: lib/models/pessoa.dart uploadFoto / uploadFotoPerfil; perfil_screen.dart
```

### D. Foto de pessoa / pet / contato

```text
tipo: foto_perfil de pessoas (humano/pet)
tabela: pessoas.foto_perfil
bucket: fotos
caminho: mesmo padrão perfil_ via uploadFoto puro
proprietário lógico do arquivo: prefixo usuario_<uploader>; linha gravada na pessoa alvo
risco: path conta no uploader, não no id da pessoa fotografada
tamanho?: NÃO
Evidência: nova_pet_screen / PessoaRepository.salvar + uploadFoto
Confiança: ALTA
```

### E. Foto de memorial

```text
tipo: memoriais.foto_perfil
tabela: memoriais
bucket: fotos (via SupabaseService._uploadFoto / salvarMemorial)
caminho: usuario_<SupabaseService.usuarioId>/app_mobile/...
proprietário: memoriais.usuario_id
Confiança: ALTA
Evidência: supabase_service.salvarMemorial
```

### F. Mídia de contribuições

```text
tipo: foto/vídeo/áudio de contribuição
tabela: contribuicoes (arquivo_url, audio_url, arquivo_tamanho bigint existe no schema SQL)
bucket: fotos
caminho: usuario_<id>/app_mobile/contrib_*
proprietário lógico: uploader (path) + usuario_dono_id / email contribuidor
tamanho: coluna arquivo_tamanho no schema; NÃO DETERMINADO se o insert Dart a preenche sempre
limite cliente: maxVideoContribuicaoBytes = 40MB
Evidência: supabase_service.salvarContribuicao; auditoria_app_supabase_fix.sql (arquivo_tamanho)
Confiança: ALTA (upload); MÉDIA (persistência de tamanho)
```

### G. Cofre

```text
tipo: cofre_itens (texto | documento)
tabela: cofre_itens (conteudo, url_arquivo)
bucket: NÃO DETERMINADO no mobile — CofreService só insert DB; UI sugere documentos mas upload Storage não encontrado em cofre_service.dart
tamanho?: NÃO no mobile
Evidência: lib/services/cofre_service.dart; lib/screens/cofre_screen.dart
Confiança: ALTA (sem upload no service); conteúdo texto ocupa DB não Storage
```

### H. Mensagens futuro / Quem sou eu

```text
tipo: texto em mensagens_futuro / quem_sou_eu
Storage: não (só DB)
Confiança: ALTA
Evidência: mensagem_futuro_service.dart; quem_sou_eu_service.dart
```

### I. Documentos (tabela legada `documentos`)

```text
tipo: documentos.caminho_arquivo + documentos.tamanho (schema)
Uso mobile: NÃO encontrado from('documentos') em lib/
Site: NÃO DETERMINADO
Confiança: ALTA (ausência mobile); BAIXA (produção)
```

### J. Share iOS / Android (pré-Storage)

```text
tipo: arquivo temporário no device / App Group
bucket: nenhum até o app abrir Nova Memória e fazer upload
iOS: ShareExtension grava share_<uuid>.jpg|mp4 + JSON no App Group group.com.aeterna.app
Android: MainActivity copia para cache do app; Flutter lê e sobe
órfãos device: possíveis se app não consumir
Confiança: ALTA
Evidência: ios/ShareExtension/ShareViewController.swift; AppDelegate.consumePendingShare; android/.../MainActivity.kt; main.dart _processarImagemCompartilhada
```

### K. Curador

```text
tipo: resultado do curador → memória (e opcionalmente mídia via fluxos de memória)
arquivos gerados pelo Curador no Storage: não há bucket próprio; usa salvarMemoriaComFoto / uploadVideoMemoria
conversa: curador_sessoes / curador_mensagens / memoriais.conversa_curador (texto JSON)
Confiança: ALTA
Evidência: curador_screen.dart; supabase_service
```

### L. Firebase Storage

```text
Conclusão: firebase_options.dart cita storageBucket Firebase — usado por FCM config, NÃO pelos uploads de memórias (que usam Supabase Storage).
Evidência: lib/firebase_options.dart vs storage.from('fotos')
Confiança: ALTA
Limitação: Não inventariar objetos Firebase como quota aEterna sem evidência de uso de mídia.
```

---

## Resumo: o que entra na futura quota

| Incluir na medição (proposta conceitual) | Motivo |
|------------------------------------------|--------|
| Objetos em bucket `fotos` sob paths de membros do espaço | Único bucket de mídia do app |
| Bytes apontados por fotos/videos/contribuicoes/avatares/memoriais | Conteúdo real |
| **Não** contar cópia por viewer | Compartilhamento é referência |
| **Não** contar App Group / cache device | Não é Storage Supabase |
| Thumbnails client-only | Não estão no bucket |
| Texto DB (memórias, quem_sou_eu) | Irrelevante vs MB de mídia — produto limita storage de arquivos |

```text
Conclusão: Quase toda mídia mobile converge para o bucket fotos com prefixo usuario_<id>/app_mobile/.
Evidência: grep storage.from em lib/ → apenas 'fotos'
Arquivo: pessoa.dart; supabase_service.dart
Confiança: ALTA
Limitação: Buckets adicionais só no console = NÃO DETERMINADO sem consulta ao Dashboard.
```
