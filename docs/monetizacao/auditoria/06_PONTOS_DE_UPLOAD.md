# 06 — Pontos de upload

**Site:** AUDITORIA DO SITE BLOQUEADA — REPOSITÓRIO NÃO DISPONÍVEL.  
**Edge Functions / admin / scripts de upload de mídia:** não encontrados como uploaders de Storage no mobile além do client Dart (send-push é push, não mídia).

---

## Flutter / Dart

### 1. `PessoaRepository.uploadFotoMemoria`

| Campo | Valor |
|-------|-------|
| Arquivo | `lib/models/pessoa.dart` |
| Função | `uploadFotoMemoria` |
| Plataforma | iOS/Android Flutter |
| Mídia | image/jpeg ou png |
| Valida tamanho? | Não |
| Valida autenticação? | Só `isConfigured` (anon key); sessão = static usuarioId |
| Verifica permissão? | Não (RLS anon) |
| Registra metadados? | Insert `fotos` + `memoria_fotos` (sem byte_size) |
| Rollback Storage se DB falhar? | Não explícito neste método |
| Risco ultrapassar limite futuro? | **Alto** — sem checagem de quota |

### 2. `PessoaRepository.uploadVideoMemoria`

| Campo | Valor |
|-------|-------|
| Função | `uploadVideoMemoria` |
| Mídia | video/mp4 → bucket `fotos` |
| Valida tamanho? | Não |
| Metadados | `videos` + `memoria_videos` |
| Rollback Storage? | Não |
| Risco limite? | **Alto** (vídeos grandes) |

### 3. `PessoaRepository.uploadFoto` / `uploadFotoPerfil`

| Campo | Valor |
|-------|-------|
| Função | `uploadFoto`, `uploadFotoPerfil` |
| Mídia | imagem perfil |
| `uploadFotoPerfil` | UPDATE `pessoas.foto_perfil` do logado |
| Valida tamanho? | Não |
| Chamadores | `perfil_screen`, `nova_pet_screen`, `salvar(pessoa)` |

### 4. `SupabaseService.salvarMemoriaComFoto` + `_uploadFoto`

| Campo | Valor |
|-------|-------|
| Arquivo | `lib/services/supabase_service.dart` |
| Função | `salvarMemoriaComFoto`, `_uploadFoto`, `_criarCaminhoArquivo` |
| Chamadores | `home_screen`, `main`, `curador_screen` (onSalvar) |
| Rollback | `_rollback` remove DB + **Storage** se falha parcial |
| Valida tamanho? | Não |

### 5. `SupabaseService.salvarMemorial`

| Campo | Valor |
|-------|-------|
| Função | `salvarMemorial` |
| Mídia | foto memorial via `_uploadFoto` |
| Valida tamanho? | Não |

### 6. `SupabaseService.salvarContribuicao`

| Campo | Valor |
|-------|-------|
| Função | `salvarContribuicao` |
| Mídia | foto / vídeo / áudio |
| Valida tamanho? | **Sim** para vídeo — `maxVideoContribuicaoBytes` (40 MB) |
| Valida auth? | isConfigured + usuarioId no path |
| Rollback Storage? | Não se insert contribuicao falhar após upload |

### 7. UI `nova_memoria_screen`

| Campo | Valor |
|-------|-------|
| Arquivo | `lib/screens/nova_memoria_screen.dart` |
| Função | fluxos create/edit chamando `uploadFotoMemoria` / `uploadVideoMemoria` |
| Nota | Mensagem de erro cita policy do bucket `fotos` |

### 8. `curador_screen`

Pode salvar memória via `salvarMemoriaComFoto` e/ou `uploadVideoMemoria`.

---

## Share Extension iOS

| Campo | Valor |
|-------|-------|
| Arquivo | `ios/ShareExtension/ShareViewController.swift` |
| Função | `copyToAppGroup` / `saveImageToAppGroup` / `writeManifest` |
| Plataforma | iOS extension |
| Mídia | image/video → App Group (não Supabase ainda) |
| Valida tamanho? | NÃO DETERMINADO no trecho auditado |
| Valida auth? | N/A (extension) |
| Registra metadados? | JSON manifesto local |
| Upload Supabase? | Posterior no app Flutter |

Consumo: `AppDelegate.consumePendingShare` → Dart `main` → tela memória → upload*.

---

## Android share

| Campo | Valor |
|-------|-------|
| Arquivo | `android/app/src/main/kotlin/com/aeterna/app/MainActivity.kt` |
| Função | handlers ACTION_SEND / SEND_MULTIPLE (image/* e video/*) |
| Destino | cache local do app |
| Upload Supabase? | Flutter após handoff |

---

## Site / painel / importações

```text
AUDITORIA DO SITE BLOQUEADA — REPOSITÓRIO NÃO DISPONÍVEL
```

Obrigatório auditar depois: todo `storage.upload`, paths, buckets, se grava tamanho, se usa service_role.

---

## Funções Supabase / scripts

SQL do repo define policies e RPCs; **não** implementa upload de arquivos.  
Edge `functions/send-push` = notificações, não Storage de mídia.

---

## Mapa de risco para M.3 (bloqueio)

Todos os pontos 1–6 precisam de:
1. leitura do consumo do espaço;
2. rejeição se `consumo + novo > limite`;
3. preferencialmente **também** no backend (hoje RLS não valida quota).
