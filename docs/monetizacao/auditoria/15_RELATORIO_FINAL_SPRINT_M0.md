# 15 — Relatório final Sprint M.0

## 1. Status

```text
STATUS: PARCIAL
```

Motivo: auditoria do **mobile** + schema documentado + proposta conceitual **completas**; auditoria do **site Streamlit** bloqueada (repositório não disponível no workspace); buckets/policies **live** no Dashboard não consultados; sem `information_schema` live.

---

## 2. Resumo executivo

A aEterna mobile autentica em `pessoas.id` (SHA-256 primário; Auth opcional), persiste sessão em SharedPreferences, e envia **toda** mídia relevante ao bucket Supabase `fotos` sob `usuario_<id>/app_mobile/`. Não há medição de quota em MB, não há planos reais (só stub na UI), não há exclusão de conta própria, e exclusões de memória/memorial em geral **não** removem objetos do Storage. Compartilhamento é por referência (`conteudo_permissoes` / colaboradores), sem duplicar arquivos. RLS documentada no repo é MVP `anon` com `using (true)` — inadequada para enforcement de cobrança. Decisões comerciais (planos 50 MB–ilimitado, espaço compartilhado, Preservação, Freeze, `.etr`) foram mapeadas em arquitetura conceitual sem implementação.

Nada disso foi implementado nesta sprint — apenas documentado.

---

## 3. Identidade recomendada

| Alternativa | Uso hoje | Risco |
|-------------|----------|-------|
| `pessoas.id` | Sessão e FKs de conteúdo no mobile | Melhor candidato |
| `auth.users.id` | Subset via `auth_user_id` | Dual auth incompleto |
| `usuarios.id` | Legado; app não consulta | Não usar como titular |
| Default `2` | Pré-login | Nunca titular |

**Recomendação preliminar:** titular comercial e membros do espaço = `pessoas.id` (humano com conta); owner de bytes = uploader/`usuario_id` do conteúdo; viewers não são owners.  
**Não é decisão definitiva** — falta site + métricas de Auth em produção (`14_`).

---

## 4. Estado atual do armazenamento

| Tema | Estado |
|------|--------|
| Criação | `uploadBinary` → bucket `fotos` |
| Onde ficam | `usuario_*/app_mobile/*` |
| Vínculo | URL em `fotos`/`videos`/`foto_perfil`/`contribuicoes` |
| Tamanho conhecido? | Quase nunca (exceto limite 40 MB vídeo contrib) |
| Exclusão | DB hard delete comum; Storage raramente |
| Riscos | Órfãos; paths com id errado; RLS aberta; site desconhecido |

---

## 5. Bloqueadores

| Tipo | Bloqueador |
|------|------------|
| Técnicos | Sem `byte_size`; delete sem Storage; dual auth |
| Produto | Perguntas em `14_` (quem paga contrib, saída do titular, etc.) |
| Banco | Modelo `billing_*` inexistente; schema live não revalidado |
| Site | Repo ausente |
| Auth | Contas só-hash vs JWT para RLS |
| RLS | Policies `using (true)` / storage path sem bind a usuário |

---

## 6. Arquitetura proposta

Ver `12_ARQUITETURA_CONCEITUAL_PROPOSTA.md`: `billing_space` + members + `storage_assets` (1× por objeto) + estados ortogonais de cobrança/armazenamento/conta; planos só por capacidade; Preservação/Freeze/`.etr` como fases posteriores.

---

## 7. Próxima sprint recomendada

```text
M.1 — Modelo de dados dos planos e espaços
```

Não iniciada.

---

## 8. Alterações realizadas

```text
Código funcional alterado: NÃO
Banco alterado: NÃO
Supabase alterado: NÃO
RLS alterada: NÃO
Storage alterado: NÃO
Autenticação alterada: NÃO
Produtos de loja criados: NÃO
Bibliotecas instaladas: NÃO
```

**Nota:** O working tree já continha, **antes** desta sprint (git status inicial da conversa), modificações em:
- `lib/services/pessoa_relacionamento_service.dart`
- `android/build/reports/problems/problems-report.html`

A Sprint M.0 **não** criou nem editou esses arquivos. Apenas adicionou documentação sob `docs/monetizacao/auditoria/`.

---

## 9. Scripts e migrations

```text
Scripts que precisam ser executados no Supabase: NENHUM
Migrations que precisam ser executadas: NENHUMA
```

Necessidades futuras (não geradas): modelo billing (M.1), colunas/tabela de tamanho (M.2), policies/RPC de quota (M.3+), etc. — apenas propostas em `13_`.

---

## 10. Working tree

### Documentação criada (untracked)

```text
docs/monetizacao/auditoria/00_RESUMO_EXECUTIVO.md
docs/monetizacao/auditoria/01_INVENTARIO_IDENTIDADES.md
docs/monetizacao/auditoria/02_INVENTARIO_CONTEUDOS_STORAGE.md
docs/monetizacao/auditoria/03_BUCKETS_E_CAMINHOS.md
docs/monetizacao/auditoria/04_MEDICAO_ARMAZENAMENTO_ATUAL.md
docs/monetizacao/auditoria/05_PROPRIEDADE_E_COMPARTILHAMENTO.md
docs/monetizacao/auditoria/06_PONTOS_DE_UPLOAD.md
docs/monetizacao/auditoria/07_PONTOS_DE_EXCLUSAO.md
docs/monetizacao/auditoria/08_LOGIN_E_ULTIMA_ATIVIDADE.md
docs/monetizacao/auditoria/09_EXCLUSAO_DE_CONTA_ATUAL.md
docs/monetizacao/auditoria/10_IMPACTO_SITE_MOBILE.md
docs/monetizacao/auditoria/11_RISCOS_RLS_SEGURANCA.md
docs/monetizacao/auditoria/12_ARQUITETURA_CONCEITUAL_PROPOSTA.md
docs/monetizacao/auditoria/13_PLANO_DE_SPRINTS_FUTURAS.md
docs/monetizacao/auditoria/14_PERGUNTAS_E_DECISOES_PENDENTES.md
docs/monetizacao/auditoria/15_RELATORIO_FINAL_SPRINT_M0.md
```

### Confirmação código funcional

Sprint M.0 não alterou `lib/`, `ios/`, `android/` (código-fonte), `pubspec.yaml`.  
Pré-existentes no tree: `pessoa_relacionamento_service.dart` + report HTML do Gradle.

### `git status --short` (capturado ao final da auditoria, antes deste arquivo 15_)

```text
 M android/build/reports/problems/problems-report.html
 M lib/services/pessoa_relacionamento_service.dart
?? docs/monetizacao/
```

Após criação deste `15_`, o untracked `docs/monetizacao/` inclui também este relatório.

### `git diff --stat` (apenas tracked modificados — pré-existentes)

```text
 android/build/reports/problems/problems-report.html |  2 +-
 lib/services/pessoa_relacionamento_service.dart     | 21 +++++++-----
 2 files changed, 17 insertions(+), 6 deletions(-)
```

Os 16 arquivos de `docs/monetizacao/auditoria/` aparecem como untracked (não entram em `git diff` até `git add`).

### Commit

```text
Commit automático: NÃO
```

Working tree deixado para revisão do Darlan.

---

## Critério de conclusão M.0

| Entregável | Status |
|------------|--------|
| 16 docs em `docs/monetizacao/auditoria/` | Sim |
| Sem alteração funcional pela sprint | Sim |
| Sem SQL/migrations/loja/billing libs | Sim |
| Evidências com confiança | Sim |
| Site auditado | Não — bloqueado |
| Live Storage/Dashboard | Não |

**Sprint M.0 = PARCIAL** até existir auditoria do site (e, idealmente, validação console Storage).
