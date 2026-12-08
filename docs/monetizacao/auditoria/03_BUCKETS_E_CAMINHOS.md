# 03 — Buckets e caminhos

**Sem acesso ao console Supabase Storage nesta sprint.** Evidência = código + SQL do repositório.

---

## Buckets conhecidos no código

| Bucket | Uso no mobile | Público? | Evidência | Confiança |
|--------|---------------|----------|-----------|-----------|
| `fotos` | Fotos, vídeos, áudios de contribuição, avatares, memorial | `getPublicUrl` usado → URL pública | `SupabaseService._bucketFotos = 'fotos'`; `storage.from('fotos')` | ALTA |
| Outros | — | — | Nenhum outro `storage.from('...')` em `lib/` | ALTA (código); buckets extras no projeto = NÃO DETERMINADO (console) |

Firebase `aeterna-94450.firebasestorage.app` em `firebase_options.dart` ≠ pipeline de memórias.

---

## Convenção de caminho (mobile)

```text
usuario_<runtimeUsuarioId>/app_mobile/<nomeArquivo>
```

Variantes de `<nomeArquivo>`:
- `<microseconds|milliseconds>_<nomeSeguro>` — memória / curador / contrib
- `perfil_<epoch>_<nomeSeguro>` — avatar / foto pessoa-pet via `uploadFoto`

```text
Conclusão: O <runtimeUsuarioId> é PessoaRepository.usuarioId ou SupabaseService.usuarioId no momento do upload (default 2 pré-login).
Evidência: _criarCaminhoArquivo; uploadFotoMemoria; uploadFoto
Arquivo: lib/services/supabase_service.dart; lib/models/pessoa.dart
Confiança: ALTA
Limitação: Paths legados usuario_<usuarios.id> podem existir em produção (migração S.3).
```

Policies SQL documentadas exigem o padrão:

```text
bucket_id = 'fotos' and name like 'usuario_%/app_mobile/%'
```

Evidência: `supabase/mvp_anon_policies.sql`; `supabase/auditoria_app_supabase_fix.sql` (seção Storage).

---

## URLs

| Mecanismo | Uso | Evidência |
|-----------|-----|-----------|
| `getPublicUrl(caminho)` | Padrão após upload | pessoa.dart / supabase_service.dart |
| Signed URL | Não encontrado em lib/ | ALTA (ausência) |
| Path relativo em `foto_perfil` | `resolverUrlFoto` normaliza path → public URL | pessoa.dart `resolverUrlFoto` |

---

## Relação arquivo ↔ tabela

| Objeto Storage | Metadado DB |
|----------------|-------------|
| Objeto em `fotos` | URL/path em `fotos.caminho_arquivo`, `videos.caminho_arquivo`, `pessoas.foto_perfil`, `memoriais.foto_perfil`, `contribuicoes.arquivo_url` / `audio_url`, opcional `cofre_itens.url_arquivo` |
| Nome do objeto | Embutido na URL; **não** há tabela `storage_objects` de domínio |

Não há FK do Postgres para `storage.objects`.

---

## Uploads / downloads / remoções

| Operação | Onde | Observação |
|----------|------|------------|
| Upload | `uploadBinary` | `upsert: false` (memória); contrib vídeo `upsert: true` |
| Download | HTTP da public URL / Image.network | Client |
| Remove Storage | Quase só `_rollback` em falha de `salvarMemoriaComFoto` | Exclusão normal de memória **não** remove objeto |

```text
Conclusão: Remoção de Storage é excepcional (rollback); exclusões de produto deixam órfãos potenciais.
Evidência: supabase_service._rollback; grep storage.remove → só esse ponto
Arquivo: lib/services/supabase_service.dart
Confiança: ALTA
Limitação: Jobs manuais/site podem limpar — NÃO DETERMINADO.
```

---

## Dependência de consulta posterior ao console

Antes de M.2, validar no Dashboard:
1. Lista real de buckets
2. Public vs private do bucket `fotos`
3. Policies efetivas em `storage.objects` (podem divergir do SQL versionado)
4. Volume / objetos órfãos sob `usuario_%/app_mobile/%`
5. Paths fora do padrão `app_mobile`
