# 05 — Propriedade e compartilhamento

**Regra de produto (auditoria):** nunca propor duplicar arquivos para contabilizar compartilhamento.

---

## Separação de papéis

| Papel | O que é hoje | Evidência |
|-------|--------------|-----------|
| Proprietário do arquivo | `fotos.usuario_id` / `videos.usuario_id` / path `usuario_<id>/...` | upload* |
| Autor do conteúdo | `memorias.usuario_id` | insert memória |
| Pessoa à qual a memória se refere | `conteudo_permissoes` papel `participante` (e pets) | salvarVinculo |
| Usuário que fez upload | Mesmo que owner nos fluxos mobile atuais | upload usa usuarioId da sessão |
| Usuários que visualizam | `compartilhado`, colaboradores, dono, RLS aberta (risco) | listarMemoriasRecebidas; colaborativos |
| Espaço que pagaria (futuro) | **Não existe** entidade; candidato = espaço do **owner/uploader**, não do viewer | decisão comercial + este inventário |

---

## Perguntas obrigatórias

### 1. Arquivo compartilhado é referenciado ou duplicado?

```text
Conclusão: Referenciado. Compartilhar grava linhas em conteudo_permissoes (papel compartilhado); não re-upload.
Evidência: salvarCompartilhamento → _salvarPermissoes insert papel
Arquivo: lib/models/pessoa.dart
Função ou trecho: salvarCompartilhamento; _salvarPermissoes
Entidade/tabela: conteudo_permissoes
Confiança: ALTA
Limitação: —
```

### 2. Quem pode excluir um arquivo compartilhado?

```text
Conclusão: UI de exclusão de história está na memória do detalhe; excluirMemoriaCompleta não checa ownership no código Dart (depende de quem chama + RLS). Na prática o dono abre a memória própria; viewer com compartilhadas_screen pode ter controles ocultos (sóLeitura).
Evidência: memoria_detalhe_screen._excluirHistoria; flag que oculta editar/excluir; excluirMemoriaCompleta
Arquivo: lib/screens/memoria_detalhe_screen.dart; lib/models/pessoa.dart
Confiança: MÉDIA (UI); BAIXA para enforcement real sob RLS anon using true
Limitação: Com RLS aberta, qualquer cliente anon poderia deletar linhas.
```

### 3. Exclusão de memória remove o arquivo (Storage)?

```text
Conclusão: Remove vínculos e linhas fotos/videos; em geral NÃO remove o objeto no bucket.
Evidência: removerFotosDaMemoria / removerVideosDaMemoria sem storage.remove; só _rollback remove Storage
Arquivo: lib/models/pessoa.dart; lib/services/supabase_service.dart
Confiança: ALTA
```

### 4. Conteúdo pode pertencer a mais de um usuário?

```text
Conclusão: Ownership singular (usuario_id). Múltiplos usuários têm acesso, não co-propriedade de storage.
Evidência: schema memorias.usuario_id; permissões separadas
Confiança: ALTA
```

### 5. Conteúdo pode aparecer para mais de uma pessoa?

```text
Conclusão: SIM — participantes, compartilhados, colaboradores de memorial, listagens.
Evidência: conteudo_permissoes; memorial_pessoas; conteudo_colaboradores
Confiança: ALTA
```

### 6. Conteúdos sem proprietário identificável?

```text
Conclusão: Possível se usuario_id NULL (schema permite NULL em memorias.usuario_id) ou path legado sem linha. Volume = NÃO DETERMINADO (sem SQL live).
Evidência: schema AGENTS.md memorias.usuario_id nullable
Confiança: MÉDIA
```

### 7. Arquivos vinculados a `usuarios.id`?

```text
Conclusão: Não no código atual (grava pessoas.id). Paths antigos usuario_<legado> podem refletir usuarios.id histórico.
Evidência: uploads usam usuarioId de PessoaRepository; migração S.3
Confiança: ALTA (código); MÉDIA (objetos legados)
```

### 8. Arquivos vinculados a `pessoas.id`?

```text
Conclusão: SIM — padrão atual (usuario_id e prefixo path).
Confiança: ALTA
```

### 9. Entidades legadas?

```text
Conclusão: contatos/usuarios não recebem uploads novos no mobile; memorial/contatos legados podem ter URLs antigas.
Confiança: MÉDIA
```

### 10. Autoria preservada no compartilhamento?

```text
Conclusão: SIM — memorias.usuario_id permanece; listarMemoriasRecebidas expõe compartilhadaPorNome / donoUsuarioId.
Evidência: supabase_service.listarMemoriasRecebidas
Confiança: ALTA
```

---

## Memorial e contribuições

- **Memorial:** `memoriais.usuario_id` = criador; `memorial_pessoas` = participantes (inclui não-falecidos); colaborador ≠ dono.
- **Contribuição:** mídia sobe no path do usuário logado que envia; moderação muda `status`, não ownership do memorial.

---

## Implicação para espaço compartilhado (conceitual)

Contabilizar bytes do **objeto uma vez** no espaço do **membro que é owner/uploader** (ou regra explícita futura “contribuição conta no espaço do dono do memorial/memória”).  
Viewer/participante **não** aumenta a quota do arquivo compartilhado.
