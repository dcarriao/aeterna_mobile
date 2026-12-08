# 00 — Resumo executivo (Sprint M.0)

**STATUS da sprint:** PARCIAL (auditoria mobile + schema documentado concluídos; site não disponível no workspace).  
**Data:** 2026-08-04  
**Escopo:** somente documentação em `docs/monetizacao/auditoria/`. Código funcional, banco, Storage, lojas e auth **não** foram alterados.

---

## O que a aEterna é hoje (evidência)

| Camada | Estado atual | Confiança |
|--------|--------------|-----------|
| Identidade de sessão (mobile) | `pessoas.id` em memória + SharedPreferences (`session_pessoa_id`) | ALTA |
| Auth | SHA-256 em `pessoas.senha_hash`/`salt` (primário); fallback opcional Supabase Auth via `auth_user_id` | ALTA |
| Tabela `usuarios` | Legada/morta no runtime mobile (sem `from('usuarios')` em `lib/`) | ALTA |
| Storage | Um bucket documentado no código: `fotos`; vídeos também sobem nesse bucket | ALTA |
| Caminhos | `usuario_<pessoas.id\|default>/app_mobile/...` | ALTA |
| Medição de quota | **Inexistente** (exceto limite cliente 40 MB em vídeo de contribuição) | ALTA |
| Planos / cobrança | Stub UI “Meu Plano” em `perfil_screen.dart`; sem uso de `planos`/`interesses_planos` | ALTA |
| Exclusão de conta própria | **Não existe** no mobile | ALTA |
| Soft-delete | Contatos/pets (`situacao='inativo'`), não a conta logada | ALTA |
| RLS | Policies MVP `anon` com `using (true)` em várias tabelas (documentadas em SQL do repo) | ALTA |
| Site Streamlit | **AUDITORIA DO SITE BLOQUEADA — REPOSITÓRIO NÃO DISPONÍVEL** | ALTA |

---

## Conclusões críticas para monetização

1. **Titular comercial futuro ≠ óbvio no schema atual.** O candidato mais forte no mobile é `pessoas.id` autenticado. `usuarios.id` e `auth.users.id` existem como legado/opcional. Confiança ALTA para o uso atual; recomendação comercial = preliminar (ver `01_` e `12_`).

2. **Não há medição de armazenamento.** `caminho_arquivo` guarda URL/path; colunas de tamanho existem em `documentos.tamanho` e `contribuicoes.arquivo_tamanho`, mas uploads principais de foto/vídeo **não** gravam tamanho. Confiança ALTA.

3. **Compartilhamento não duplica arquivo.** Viewer = `conteudo_permissoes` / `conteudo_colaboradores` / `memorial_pessoas`; owner = `memorias.usuario_id` / `fotos.usuario_id` / `videos.usuario_id`. Confiança ALTA.

4. **Exclusão de memória remove linhas de `fotos`/`videos`, mas em geral não chama `storage.remove`** (exceto rollback em falha de `salvarMemoriaComFoto`). Risco de órfãos no bucket. Confiança ALTA.

5. **Último acesso confiável para Freeze (>1 ano) não existe no mobile.** Só `push_dispositivos.last_seen_at` em upsert de token. Confiança ALTA.

6. **RLS anon aberta impede enforcement server-side de quota** se o cliente for contornado. Qualquer limite só no Flutter é insuficiente. Confiança ALTA.

---

## Decisões comerciais aprovadas (produto — não implementadas)

- Planos = **somente armazenamento** (50 MB grátis … ilimitado pago).
- Espaço compartilhado nos planos pagos (pool único; máx. 10 usuários).
- No limite: bloquear operações que aumentam storage; manter login/view/edit texto/delete/export/conta.
- Após fim do pago: **Modo de Preservação** (sem exclusão imediata).
- Exclusão definitiva só sob pedido explícito; oferecer `.etr` antes.
- Freeze futuro para inatividade >1 ano (não implementar agora).

Detalhe: `12_ARQUITETURA_CONCEITUAL_PROPOSTA.md`.

---

## Bloqueadores para sprints futuras

| Tipo | Bloqueador |
|------|------------|
| Site | Repo Streamlit ausente — uploads/exclusões/auth do site = NÃO DETERMINADO |
| Banco live | Schema desta auditoria = dump em AGENTS.md + SQL do repo, **não** `information_schema` live |
| Auth | Dual path (hash app vs Auth); `criarUsuario` atual não faz `signUp` |
| RLS | Policies `using (true)` — quota/plano não podem ser confiáveis só no client |
| Medição | Sem bytes por objeto nos uploads principais |
| Atividade | Sem `ultimo_acesso` no app para Freeze |

---

## Próxima sprint recomendada

**M.1 — Modelo de dados dos planos e espaços** (somente desenho/migration futura; não iniciada nesta sprint).

---

## Declarações

```text
Código funcional alterado: NÃO
Banco alterado: NÃO
Supabase alterado: NÃO
RLS alterada: NÃO
Storage alterado: NÃO
Autenticação alterada: NÃO
Produtos de loja criados: NÃO
Bibliotecas instaladas: NÃO
Scripts Supabase a executar: NENHUM
Migrations a executar: NENHUMA
Commit: NÃO (working tree para revisão do Darlan)
```
