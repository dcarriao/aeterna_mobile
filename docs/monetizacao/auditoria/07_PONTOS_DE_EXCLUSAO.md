# 07 — Pontos de exclusão

Nenhum fluxo foi executado. Apenas leitura de código.

---

## Memória + mídias

| Campo | Valor |
|-------|-------|
| Arquivo | `lib/models/pessoa.dart` |
| Função | `excluirMemoriaCompleta` |
| Entidade | memória + fotos/vídeos vinculados + permissões |
| Remove banco? | Sim (`memorias`, `memoria_fotos`/`fotos`, `memoria_videos`/`videos`, `conteudo_permissoes`) |
| Remove Storage? | **Não** (nas funções removerFotos/Videos) |
| Preserva referência? | Não — hard delete linhas |
| Pode quebrar terceiros? | Viewers perdem acesso; contribuições ligadas à memória = NÃO DETERMINADO se há cascade |
| Cascade? | Manual sequencial no Dart |
| Soft delete? | Não |
| Mobile | `memoria_detalhe_screen._excluirHistoria` |
| Site | NÃO DETERMINADO |

---

## Fotos/vídeos isolados

| Função | Banco | Storage |
|--------|-------|---------|
| `removerFotosDaMemoria` | delete vínculos + `fotos` | Não |
| `removerVideosDaMemoria` | delete vínculos + `videos` | Não |
| `_rollback` | delete parcial | **Sim** `storage.remove` |

---

## Pessoa / pet (contato)

| Campo | Valor |
|-------|-------|
| Função | `PessoaRepository.remover` |
| Entidade | contato/pet criado pelo usuário |
| Remove banco? | Soft: `situacao='inativo'`; hard delete só `conteudo_permissoes` da pessoa |
| Remove Storage? | Não (foto_perfil órfã possível) |
| Guards | `criado_por_id == usuarioId`; recusa `situacao=='ativo'`; UI bloqueia autoexclusão |
| Mobile | `pessoa_detalhe_screen._excluir` |
| Conta própria | **Não** — mensagem "Você não pode excluir a própria conta por aqui." |

---

## Relacionamento

| Função | `PessoaRelacionamentoService.inativar` / `deletar` |
| Entidade | `pessoas_relacionamentos` |
| Soft | `confirmado=false` (inativar) |
| Hard | delete 2 direções |
| Storage | N/A |

---

## Memorial

| Campo | Valor |
|-------|-------|
| Função | `SupabaseService.excluirMemorial` |
| Remove banco? | `memorial_pessoas`, `contribuicoes` (do memorial), `conteudo_colaboradores`, `memoriais` |
| Remove Storage? | **Não** (foto_perfil / mídias de contribuição) |
| Risco terceiros | Contribuições apagadas com o memorial; colaboradores perdem acesso |
| Mobile | `memorial_detalhe_screen._excluirMemorial` |

---

## Contribuição (moderação)

| Função | `moderarContribuicao` |
| Comportamento | Soft status `aprovado`/`rejeitado` — **não** apaga mais ao rejeitar (comentário no código) |
| Storage | Objeto permanece |

---

## Cofre / mensagens futuro / quem sou eu

| Serviço | Delete |
|---------|--------|
| `CofreService.remover` | Hard delete linha `cofre_itens` (Storage se url_arquivo = NÃO DETERMINADO limpeza) |
| `MensagemFuturoService` | `.delete()` na tabela |
| `QuemSouEuService` | update/delete texto |

---

## Conta / usuário / auth.users

| Existe exclusão de conta? | **Não** no mobile |
| Exclui auth.users? | Não encontrado |
| Exclui usuarios? | Não |
| Exclui pessoas (self)? | Não |
| Tokens push | `desativarDispositivoAtual` existe mas **não** é chamado no logout |

Evidência logout: `main.dart` limpa SharedPreferences apenas.

---

## Dados compartilhados

Remover participante das permissões ≠ apagar arquivo do dono.  
Soft-delete pessoa remove `conteudo_permissoes` dela — memórias de terceiros permanecem.

---

## Riscos agregados

1. **Órfãos Storage** após exclusões de produto.  
2. **Hard delete memorial** remove contribuições sem limpar bucket.  
3. **Sem exclusão de conta** — requisito futuro M.13 ainda sem base.  
4. **RLS aberta** — exclusão não é só “quem a UI deixa”.  
5. Troca de avatar sem delete do objeto anterior.
