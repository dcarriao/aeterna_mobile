# 09 — Exclusão de conta atual

Mapeamento do que **existe** vs o que a exclusão definitiva futura exigirá. **Não corrigir nesta sprint.**

---

## Respostas (mobile)

| # | Pergunta | Resposta | Confiança |
|---|----------|----------|-----------|
| 1 | Exclusão dentro do mobile? | **Não** (só soft-delete de contatos/pets; UI bloqueia self) | ALTA |
| 2 | Exclusão no site? | **NÃO DETERMINADO** (repo ausente) | — |
| 3 | Exclui `auth.users`? | Não encontrado | ALTA (mobile) |
| 4 | Exclui `usuarios`? | Não | ALTA |
| 5 | Exclui `pessoas`? | Soft `inativo` só para contatos elegíveis; não self | ALTA |
| 6 | Exclui memórias? | Só via exclusão de memória individual, não “minha conta” | ALTA |
| 7 | Exclui arquivos Storage? | Quase nunca (órfãos) | ALTA |
| 8 | Exclui tokens? | RPC existe; logout não chama | ALTA |
| 9 | Exclui relações? | Não no soft-delete de pessoa (só permissões da pessoa) | ALTA |
| 10 | Exclui conteúdo compartilhado? | N/A self; ao apagar memória própria remove acesso de viewers | ALTA |
| 11 | Preserva refs de terceiros? | Soft-delete contato remove permissões dela; não anonimiza nome em contribuições de terceiros | MÉDIA |
| 12 | Anonimização? | Não | ALTA |
| 13 | Confirmação? | Dialogs para memória/pessoa/memorial; não há fluxo de conta | ALTA |
| 14 | Processamento assíncrono? | Não | ALTA |
| 15 | Recuperação? | Soft `inativo` teoricamente reversível por SQL; sem UI | MÉDIA |
| 16 | Soft delete? | Sim para contatos/pets | ALTA |
| 17 | Risco de órfãos? | **Sim** (Storage) | ALTA |
| 18 | Risco de exclusão excessiva? | `excluirMemorial` apaga contribuições; RLS aberta | ALTA |

---

## Evidências-chave

```text
Conclusão: Não há "excluir minha conta" no app.
Evidência: pessoa_detalhe_screen mensagem autoexclusão; remover() guards; perfil sem ação de delete account
Arquivo: lib/screens/pessoa_detalhe_screen.dart; lib/models/pessoa.dart; lib/screens/perfil_screen.dart
Confiança: ALTA
```

```text
Conclusão: Princípio comercial futuro exige .etr antes da exclusão definitiva — hoje não há exportação.
Evidência: ausência de .etr / export bundle no código
Confiança: ALTA
```

---

## Riscos para o desenho M.13

1. Pessoa A é participante em memórias de B → exclusão de A não pode apagar memórias de B.  
2. Pessoa A é `criado_por` de contatos pendentes → decidir soft vs anonimizar.  
3. Memorial de A com contribuições de C → limpar Storage das mídias de C sob path de quem?  
4. Relacionamentos bidirecionais → manter aresta com nó anonimizado vs apagar.  
5. `auth.users` órfão se só apagar `pessoas`.  
6. Espaço compartilhado pago → titular sai vs participantes (produto).  

Site deve ser auditado antes de qualquer implementação (uploads, deletes, auth admin).
