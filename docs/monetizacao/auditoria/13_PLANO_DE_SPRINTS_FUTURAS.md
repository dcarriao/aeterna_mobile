# 13 — Plano de sprints futuras

Numeração alinhada ao pedido do Darlan (ajustável). **Nenhuma destas sprints foi iniciada.**  
Cada item lista: objetivo, dependências, tabelas/arquivos impactados (estimativa), riscos, testes, migration?, impacto site+mobile.

---

### M.1 — Modelo de dados dos planos e espaços
- **Objetivo:** Tabelas/conceitos de espaço, membros, planos, estados (sem billing store).  
- **Deps:** M.0; decisão titular=`pessoas.id`.  
- **Tabelas:** novas `billing_*` (ou evolução de `planos`); **não** misturar com `pessoas.situacao`.  
- **Arquivos:** docs → depois models Dart + site.  
- **Riscos:** confundir convite familiar com membro de espaço.  
- **Testes:** constraints max 10; free não compartilha.  
- **Migration:** Sim (futura).  
- **Site+mobile:** Ambos leem o mesmo modelo.

### M.2 — Medição confiável do Storage
- **Objetivo:** `byte_size` + path + reconciliação; soma por espaço.  
- **Deps:** M.1; inventário buckets console; auditoria site uploads.  
- **Tabelas:** assets / colunas tamanho.  
- **Arquivos:** todos upload points (06_).  
- **Riscos:** órfãos; paths legados; site divergente.  
- **Testes:** upload 1B/1MB; delete; reconciliação.  
- **Migration:** Sim.  
- **Site+mobile:** Obrigatório paridade de gravação de tamanho.

### M.3 — Limites e bloqueio de upload
- **Objetivo:** Recusar ops que aumentam bytes no `at_limit`.  
- **Deps:** M.2; caminho server-side (senão inseguro — 11_).  
- **Arquivos:** upload*; UX erros.  
- **Riscos:** bypass anon; race dois uploads.  
- **Testes:** at_limit; delete libera; texto ainda edita.  
- **Migration:** Policies/RPC.  
- **Site+mobile:** Ambos.

### M.4 — Compartilhamento do espaço
- **Objetivo:** Convidar até 9 membros; pool único.  
- **Deps:** M.1.  
- **Riscos:** misturar com `convites_familiares`.  
- **Testes:** 11º membro rejeitado; free bloqueado.  
- **Migration:** Sim.  
- **Site+mobile:** Ambos.

### M.5 — Interface de consumo
- **Objetivo:** Mostrar usado/limite/membros (substituir stub perfil).  
- **Deps:** M.2.  
- **Arquivos:** `perfil_screen.dart` + site.  
- **Migration:** Não necessariamente.  
- **Site+mobile:** Ambos.

### M.6 — Modo de Preservação
- **Objetivo:** Estados e regras quando pago → free com >50 MB.  
- **Deps:** M.1–M.3.  
- **Riscos:** user pensa que perdeu dados.  
- **Testes:** cancelamento não apaga; renew restaura.  
- **Migration:** Sim (flags).  
- **Site+mobile:** Ambos.

### M.7 — Seleção dos 50 MB visíveis
- **Objetivo:** UI escolha + auto newest→largest→oldest.  
- **Deps:** M.6.  
- **Testes:** determinismo da ordenação.  
- **Migration:** flags seleção.  
- **Site+mobile:** Ambos.

### M.8 — Arquitetura do formato `.etr`
- **Objetivo:** Spec entidades, remapeamento, o que não vai.  
- **Deps:** inventários 01–05; **não** crypto final se ainda aberto.  
- **Migration:** Não.  
- **Site+mobile:** Spec compartilhada.

### M.9 — Exportação `.etr`
- **Objetivo:** Gerar/baixar arquivo.  
- **Deps:** M.8; M.2 (lista arquivos).  
- **Riscos:** dados de terceiros; tamanho.  
- **Migration:** Possível job.  
- **Site+mobile:** Ambos ou um gera e o outro consome.

### M.10 — Importação `.etr`
- **Objetivo:** Restaurar em conta nova/freeze.  
- **Deps:** M.9.  
- **Riscos:** ID collision; quota.  
- **Migration:** RPC import.  
- **Site+mobile:** Ambos.

### M.11 — Freeze de contas inativas
- **Objetivo:** Job >1 ano → `.etr` → purge → `freeze`.  
- **Deps:** M.8–M.9; atividade (08_ / feature activity).  
- **Riscos:** falso positivo sessão persistente.  
- **Migration:** status + job.  
- **Site+mobile:** Login ambos respeitam freeze.

### M.12 — Recuperação de conta congelada
- **Deps:** M.10–M.11.  
- **Testes:** login freeze → restore.  

### M.13 — Exclusão definitiva
- **Objetivo:** Pedido explícito + oferta `.etr` + purge seguro.  
- **Deps:** M.9; mapa refs terceiros (09_).  
- **Riscos:** apagar conteúdo alheio; Storage órfão.  
- **Site+mobile:** Ambos + LGPD.

### M.14 — Backend de cobrança
- **Objetivo:** Entitlements, recibos, webhook → `billing_state`.  
- **Deps:** M.1.  
- **Riscos:** secrets; replay.  
- **Site+mobile:** source of truth server.

### M.15 — Apple StoreKit
- **Deps:** M.14; **não** nesta sprint M.0.  
- **Impacto:** iOS only + server validate.

### M.16 — Google Play Billing
- **Deps:** M.14.  
- **Impacto:** Android + server.

### M.17 — Compatibilidade com o site
- **Objetivo:** Fechar gaps da auditoria site; paridade limites/preservação.  
- **Deps:** repo site disponível; M.1–M.7 mínimos.  

### M.18 — Testes integrados
- **Objetivo:** Matriz mobile+site+Storage+billing sandbox.  

### M.19 — Preparação para publicação
- **Objetivo:** Produtos loja, privacidade, suporte, feature flags, rollback.

---

## Ordem recomendada (crítica)

`M.1 → M.2 → (segurança RLS paralela) → M.3 → M.4 → M.5 → M.6 → M.7`, depois trilho `.etr`/Freeze/exclusão (`M.8+`), depois lojas (`M.14–16`), site (`M.17`), testes/pub (`M.18–19`).

**Próxima única a iniciar após aprovação do Darlan:** **M.1**.
