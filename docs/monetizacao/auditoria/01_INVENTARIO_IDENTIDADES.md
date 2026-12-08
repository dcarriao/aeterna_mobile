# 01 — Inventário de identidades

**Fonte de schema:** dump documentado em `AGENTS.md` / `CLAUDE.md` (47 tabelas) + SQL em `supabase/` + código `lib/`.  
**Não** foi consultado `information_schema` live.  
**Site:** AUDITORIA DO SITE BLOQUEADA — REPOSITÓRIO NÃO DISPONÍVEL (uso no site = NÃO DETERMINADO salvo onde `docs/parity-mobile-site.md` afirma paridade de regras).

Formato de evidência por identidade abaixo.

---

## Matriz resumida

| Identidade | Tabela.coluna | Autenticado? | Pessoa? | Legado? | Mobile | Site | Risco cobrança | Risco espaço compartilhado | Risco `.etr` |
|------------|---------------|--------------|---------|---------|--------|------|----------------|----------------------------|--------------|
| Conta sessão app | `pessoas.id` | Sim (após login) | Sim (`tipo=humano`) | Não (canônico app) | Sim | TBD | ALTO se confundir com pet/pendente | ALTO (titular vs participante) | Remap IDs |
| Default pré-login | `PessoaRepository.usuarioId=2` | Não | — | Default código | Sim | Proibido usar como real | CRÍTICO se persistir uploads | CRÍTICO | N/A |
| Legacy usuário | `usuarios.id` | Histórico | Não (tabela morta app) | Sim | Só via `_legacy_usuario_id` | TBD | Confusão de FK | Paths `usuario_2` | Não restaurar como PK |
| Supabase Auth | `auth.users.id` ↔ `pessoas.auth_user_id` | Opcional | Link | Parcial | Fallback login | TBD | Contas só-hash sem Auth | — | Não exportar secrets |
| `pessoas.auth_id` (text) | `pessoas.auth_id` | Não usado no login Dart | — | Possível legado | Mapeado no model | TBD | Baixo (morto?) | — | NÃO DETERMINADO |
| Owner memória | `memorias.usuario_id` → `pessoas.id` | Autor | Sim | — | Sim | Paridade doc | Contabilizar no espaço do autor | Não no viewer | Exportar autoria |
| Owner foto/vídeo | `fotos.usuario_id` / `videos.usuario_id` | Uploader | Sim | — | Sim | TBD | Bytes do uploader | Não duplicar p/ viewer | Paths + owner |
| Contato/pet | `pessoas.id` `tipo`/`situacao` | Conta só se humano+senha | Sim | — | Sim | TBD | Pet ≠ titular | Não convidar pet a plano | Incluir como entidade |
| Participante memória | `conteudo_permissoes.pessoa_id` papel `participante` | Pode ou não | Sim | — | Sim | Doc paridade | **Não** é dono do storage | Viewer | Remap |
| Compartilhado | mesmo, papel `compartilhado` | Pode ou não | Sim | — | Sim | Doc | **Não** paga storage do arquivo | Viewer | Remap |
| Colaborador memorial | `conteudo_colaboradores.usuario_id` | Sim tipicamente | Sim | — | Sim | TBD | Viewer/editor ≠ owner memorial | — | Remap |
| Memorial owner | `memoriais.usuario_id` | Criador | Sim | — | Sim | TBD | Foto memorial no espaço do criador | — | Remap |
| Criador contato | `pessoas.criado_por_id` | Criador | Sim | — | Soft-delete gate | TBD | — | — | — |
| Push device | `push_dispositivos.pessoa_id` | Device↔pessoa | Sim | — | Sim | N/A | — | — | Excluir tokens |
| Destinatário msg | `mensagens_futuro.destinatario_id` | — | Sim | — | Sim | TBD | Texto no DB | — | Remap |
| Contribuidor | email/nome em `contribuicoes` | Pode ser anônimo email | Fraco | — | Sim | TBD | Mídia contrib no path do uploader logado | — | Metadados |

---

## Identidades detalhadas

### 1. `pessoas.id` — identidade canônica do mobile

```text
Conclusão: Após login, a sessão do app é pessoas.id (PessoaRepository.usuarioId / SupabaseService.usuarioId).
Evidência: SharedPreferences session_pessoa_id; login_screen / cadastro_screen / main._carregarSessao.
Arquivo: lib/models/pessoa.dart; lib/main.dart; lib/screens/login_screen.dart; lib/screens/cadastro_screen.dart
Função ou trecho: autenticarUsuario, criarUsuario, _carregarSessao
Entidade/tabela: pessoas.id
Confiança: ALTA
Limitação: Site não auditado neste workspace.
```

Campos relevantes: `auth_user_id`, `auth_id`, `senha_hash`, `salt`, `tipo` (`humano`|`pet`), `situacao` (`pendente`|`ativo`|`inativo`), `falecido`, `criado_por_id`, `_legacy_usuario_id`.

**Não é usuário autenticado:** pet; humano `pendente` sem senha (contato); `inativo` (soft-delete).

---

### 2. Default `usuarioId = 2`

```text
Conclusão: Valor DEFAULT de código antes do login; sobrescrito no login. NÃO é a conta do Darlan (que é pessoas.id=5 em produção — dado operacional, não constante de código).
Evidência: static int usuarioId = 2; AGENTS.md seção 4.
Arquivo: lib/models/pessoa.dart; lib/services/supabase_service.dart
Função ou trecho: declaração estática usuarioId
Entidade/tabela: N/A (constante de runtime)
Confiança: ALTA
Limitação: Se upload ocorrer sem login, path vira usuario_2/... — risco histórico.
```

---

### 3. `usuarios.id` (legado)

```text
Conclusão: Tabela documentada no schema; app mobile não consulta usuarios. Ponte: pessoas._legacy_usuario_id + migração de session_user_id.
Evidência: grep from('usuarios') em lib/ vazio; main.dart migração de sessão legada.
Arquivo: lib/main.dart; AGENTS.md schema usuarios; supabase/sprint_s3_*
Função ou trecho: _carregarSessao (session_user_id → _legacy_usuario_id)
Entidade/tabela: usuarios.id; pessoas._legacy_usuario_id
Confiança: ALTA (mobile); site = NÃO DETERMINADO
Limitação: Paths Storage antigos usuario_<legado> podem existir em produção.
```

---

### 4. `auth.users.id` / `pessoas.auth_user_id`

```text
Conclusão: Usado no fallback signInWithPassword e em avaliações de recuperação. criarUsuario atual (código no disco) ativa/cria via hash em pessoas — sem evidência de signUp Auth no fluxo transparente atual.
Evidência: autenticarUsuario fallback; avaliarRecuperacaoSenha.
Arquivo: lib/models/pessoa.dart
Função ou trecho: autenticarUsuario; avaliarRecuperacaoSenha; criarUsuario
Entidade/tabela: auth.users (externa); pessoas.auth_user_id
Confiança: ALTA para leitura do código; BAIXA para % de contas com auth_user_id em produção (sem SELECT live).
Limitação: Dual auth complica titular comercial e exclusão de conta.
```

---

### 5. `pessoas.auth_id` (text)

```text
Conclusão: Campo no model Pessoa; login não usa para autenticação.
Evidência: Pessoa.fromMap / toMap inclui auth_id; autenticarUsuario não filtra por auth_id.
Arquivo: lib/models/pessoa.dart
Função ou trecho: model fields; autenticarUsuario
Entidade/tabela: pessoas.auth_id
Confiança: ALTA (não usado no login app)
Limitação: Uso histórico/site = NÃO DETERMINADO.
```

---

### 6. Proprietário / autor de memória

```text
Conclusão: memorias.usuario_id = pessoas.id do autor. Participar ≠ ser dono (docs + código).
Evidência: salvarMemoriaComFoto insert usuario_id; listarMemorias filtra eq usuario_id; docs/parity-mobile-site.md.
Arquivo: lib/services/supabase_service.dart; docs/parity-mobile-site.md
Função ou trecho: salvarMemoriaComFoto; listarMemorias
Entidade/tabela: memorias.usuario_id → pessoas(id)
Confiança: ALTA
Limitação: —
```

---

### 7. Proprietário de arquivo (foto/vídeo)

```text
Conclusão: fotos.usuario_id e videos.usuario_id gravados com PessoaRepository.usuarioId / SupabaseService.usuarioId no upload. Path Storage usa o mesmo id no prefixo usuario_*.
Evidência: uploadFotoMemoria; uploadVideoMemoria; _criarCaminhoArquivo.
Arquivo: lib/models/pessoa.dart; lib/services/supabase_service.dart
Função ou trecho: uploadFotoMemoria; uploadVideoMemoria; _criarCaminhoArquivo
Entidade/tabela: fotos.usuario_id; videos.usuario_id; storage.objects.name
Confiança: ALTA
Limitação: Prefixo path = id de runtime no momento do upload (pode ser default 2 se bug de sessão).
```

---

### 8. Participante vs compartilhado vs colaborador

```text
Conclusão: Três eixos de acesso distintos; nenhum transfere ownership de storage.
Evidência: comentários S.9.3.2; salvarVinculo / salvarCompartilhamento; listarMemoriaisColaborativos.
Arquivo: lib/models/pessoa.dart; lib/services/supabase_service.dart
Função ou trecho: _salvarPermissoes; listarMemoriaisColaborativos
Entidade/tabela: conteudo_permissoes.papel; conteudo_colaboradores; memorial_pessoas
Confiança: ALTA
Limitação: —
```

---

### 9. `dbUsuarioId` / `legadoUsuarioId`

```text
Conclusão: Getter existe; login atual zera legadoUsuarioId. Sem call sites de runtime de dbUsuarioId (documentado também em docs/auditoria_s8_8.md).
Evidência: pessoa.dart getter; grep uso runtime.
Arquivo: lib/models/pessoa.dart
Função ou trecho: dbUsuarioId
Entidade/tabela: N/A
Confiança: ALTA
Limitação: —
```

---

## Quem poderia ser titular / participante / conta / owner (preliminar — não decisão final)

| Papel futuro | Candidato | Alternativas | Risco |
|--------------|-----------|--------------|-------|
| Conta autenticada | `pessoas.id` (humano com senha ou auth) | `auth.users.id` | Dual auth |
| Titular comercial | `pessoas.id` do pagador | Novo `billing_accounts` | Misturar com pet/falecido |
| Participante do espaço | `pessoas.id` convidado | e-mail pendente | Pendente sem conta |
| Proprietário de conteúdo | `memorias.usuario_id` / `fotos.usuario_id` | — | Viewer ≠ owner |

```text
Conclusão: Recomendação PRELIMINAR — ancorar autenticação e titular em pessoas.id (humano ativo); NÃO usar usuarios.id; NÃO usar default 2; separar explicitamente “membro do espaço” de “pessoa da árvore”.
Evidência: inventário acima
Arquivo: este documento + 12_
Função ou trecho: N/A
Entidade/tabela: pessoas
Confiança: MÉDIA (falta auditoria site + volume produção auth_user_id)
Limitação: Decisão comercial/técnica final fica para M.1 após site + métricas live.
```
