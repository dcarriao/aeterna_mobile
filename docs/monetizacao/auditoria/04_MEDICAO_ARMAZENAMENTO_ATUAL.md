# 04 — Medição de armazenamento atual

---

## Respostas às 15 perguntas da auditoria

| # | Pergunta | Resposta | Confiança | Evidência |
|---|----------|----------|-----------|-----------|
| 1 | Existe coluna de tamanho? | **Parcial.** `documentos.tamanho`, `contribuicoes.arquivo_tamanho` (schema). `fotos`/`videos` **não** têm coluna tamanho no dump AGENTS.md. | ALTA | AGENTS.md schema; SQL contribuicoes |
| 2 | Tamanho obtido antes do upload? | **Só** em vídeo de contribuição (`bytes.lengthInBytes > maxVideoContribuicaoBytes`). Uploads de memória/avatar **não** medem. | ALTA | `salvarContribuicao` |
| 3 | Tamanho salvo depois do upload? | **NÃO DETERMINADO** se `arquivo_tamanho` é preenchido no insert Dart (campo existe no schema; `toMap` de Contribuicao precisa conferência pontual). Fotos/vídeos: **não**. | MÉDIA | contribuicao.dart / salvarContribuicao |
| 4 | Cálculo por usuário? | **Não** | ALTA | ausência de quota service |
| 5 | Cálculo por pessoa? | **Não** (timeline conta ids de fotos/vídeos, não bytes) | ALTA | pessoa_timeline_service.dart |
| 6 | Cálculo por bucket? | **Não** no app | ALTA | — |
| 7 | Limitação atual? | Stub UI 100 histórias / 15 contatos (não storage). Vídeo contrib 40 MB. Storage policy path pattern. | ALTA | perfil_screen; supabase_service |
| 8 | Validação só Flutter? | Limite 40 MB = cliente. Sem enforcement de quota total. | ALTA | — |
| 9 | Validação backend? | RLS path `usuario_%/app_mobile/%`; possível teto API ~50 MB (comentário 413). Sem tabela de quota. | MÉDIA | comentários código + SQL policies |
| 10 | Site upload caminho diferente? | **NÃO DETERMINADO** — repo site ausente | — | 10_ |
| 11 | Mobile e web mesmas funções? | **NÃO DETERMINADO** | — | — |
| 12 | Thumbnails contabilizados? | Thumbnails de momento = memória device; preview vídeo = `video_player` client. **Não** no bucket. | ALTA | moment_detection_service; widgets |
| 13 | Arquivos compartilhados duplicados? | **Não** — permissões referenciam conteúdo | ALTA | conteudo_permissoes |
| 14 | Excluídos continuam contabilizados? | Se objeto Storage órfão permanece, **sim** no bucket; no DB, linha some | ALTA | 07_ |
| 15 | Cache/temp no Storage? | Não identificado padrão temp no bucket; temp = device/App Group | ALTA | ShareExtension |

---

## Estado atual (síntese)

```text
Conclusão: Não existe medição confiável de armazenamento por titular/espaço. O app não pode implementar limite 50 MB–2 GB com os metadados atuais de fotos/vídeos.
Evidência: inserts em fotos/videos sem tamanho; ausência de serviço de quota
Arquivo: lib/models/pessoa.dart (upload*); lib/services/supabase_service.dart
Função ou trecho: uploadFotoMemoria; uploadVideoMemoria; _uploadFoto; salvarContribuicao
Entidade/tabela: fotos; videos; contribuicoes.arquivo_tamanho
Confiança: ALTA
Limitação: Produção pode ter objetos medíveis via API Storage Admin — não consultada.
```

---

## Alternativas técnicas futuras (não implementar agora)

### A. Metadados no upload (client + server)

1. Antes de `uploadBinary`, ler `bytes.lengthInBytes`.
2. Persistir `byte_size`, `mime`, `storage_path`, `sha256` opcional em tabela de domínio ou colunas novas.
3. Incrementar contador do **espaço** (não por viewer).

**Prós:** simples no mobile. **Contras:** site precisa igual; cliente mentiroso se RLS aberta.

### B. Fonte da verdade = Storage API / Edge Function

Periodicamente ou no webhook: listar/head objetos sob prefixos dos membros do espaço; somar `content-length`.

**Prós:** cobre órfãos. **Contras:** custo; paths legados; precisa mapear path→espaço.

### C. Híbrido (recomendado conceitualmente para M.2)

- Gravar tamanho no upload (A).
- Job de reconciliação (B) para órfãos e drift.
- Contabilizar **uma vez** por objeto; viewers não somam.
- Espaço compartilhado = soma dos objetos cujo `billing_space_id` (futuro) = espaço, tipicamente owner = uploader membro.

### D. O que não fazer

- Duplicar arquivo por compartilhamento para “contar de novo”.
- Contar só linhas `fotos` sem validar objeto.
- Confiar só no Flutter sem checagem server-side (RLS atual permite bypass).

---

## Stub “Meu Plano” (não é medição)

```text
Conclusão: UI mostra limites fictícios de contagem (histórias/contatos), não MB.
Evidência: _LimiteProgressRow max: 100 / 15; texto "integração de pagamentos futura"
Arquivo: lib/screens/perfil_screen.dart
Confiança: ALTA
```
