# 12 — Arquitetura conceitual proposta

**Somente desenho.** Sem SQL, sem código, sem migrations.  
Baseada na auditoria mobile + decisões comerciais aprovadas + schema documentado.  
Itens sem evidência suficiente = preliminares / NÃO DETERMINADO.

---

## Princípios

1. Monetização = **capacidade de armazenamento**, não feature gates.  
2. Um objeto Storage conta **uma vez**; compartilhar não duplica.  
3. Viewer ≠ owner ≠ titular do plano (podem coincidir na mesma `pessoas.id`).  
4. Pessoa da árvore (`tipo=pet` / pendente / falecido) ≠ automaticamente membro do espaço.  
5. Estado de **cobrança**, estado de **armazenamento** e status de **conta** (`ativo`/`pendente`/`inativo`/`freeze`) são eixos **ortogonais**.  
6. Site e mobile compartilham o mesmo modelo (site ainda não auditado).

---

## Identidade

| Conceito | Definição proposta | Ancoragem atual |
|----------|-------------------|-----------------|
| Usuário autenticado | Humano que passou por login (hash e/ou Auth) | `pessoas.id` + sessão; opcional `auth_user_id` |
| Pessoa | Nó social (humano/pet, vivo/falecido, pendente) | `pessoas` |
| Titular comercial | Membro que possui/assina o plano do espaço | Futuro: `billing_spaces.owner_pessoa_id` → `pessoas.id` |
| Participante do espaço | Até 9 convidados + titular (máx. 10) | Futuro: `billing_space_members` |
| Proprietário de conteúdo | Quem “paga” o byte no espaço | Em geral `fotos.usuario_id` / autor da memória; contribuições: decidir (ver 14_) |

**Recomendação preliminar:** titular e membros = `pessoas.id` humanos com conta; **não** `usuarios.id`.  
**Confiança:** MÉDIA (falta site + % Auth).

---

## Espaço compartilhado

```text
billing_space (conceitual)
  id
  owner_pessoa_id          # titular
  plan_code                # free|200mb|500mb|1gb|2gb|unlimited
  capacity_bytes           # ex.: 50MiB, 200MiB, ...
  consumption_bytes        # soma reconciliada
  storage_state            # normal|near_limit|at_limit|preservation|frozen_space?
  billing_state            # active|canceled|expired|grace|refunded|revoked
  max_members              # 1 se free; 10 se pago
```

```text
billing_space_members
  space_id
  pessoa_id
  role                     # owner|member
  status                   # invited|active|removed
```

**Regra comercial:** free **não** compartilha (`max_members=1`).  
Pago: pool único (ex. 200 MB para o grupo, não 200 MB × 10).

Consumo = Σ `byte_size` dos objetos cujo `billing_space_id` = espaço (tipicamente derivados do owner membro).  
**Não** somar por viewer.

---

## Plano

| Código | Capacidade | Preço (aprovado) | Compartilhável |
|--------|------------|------------------|----------------|
| `free` | 50 MB | R$ 0 | Não |
| `mb_200` | 200 MB | 9,99/mês · 99,99/ano | Sim (≤10) |
| `mb_500` | 500 MB | 19,99 · 199,99 | Sim |
| `gb_1` | 1 GB | 29,99 · 299,99 | Sim |
| `gb_2` | 2 GB | 39,99 · 399,99 | Sim |
| `unlimited` | Sem teto comercial | 59,99 · 599,99 | Sim; **ainda medir**; abuse policy futura |

Origem futura da compra: StoreKit / Play Billing / possível web (M.14–M.17) — fora de M.0.

Tabela legada `planos` / `interesses_planos` **não** modela isso hoje; reusar vs criar = decisão M.1 (ver 14_).

---

## Estado de cobrança

`active` | `canceled` | `expired` | `grace` | `refunded` | `revoked`

Transição típica para Preservação: plano pago deixa de estar `active` **e** `consumption_bytes > 50MB` → `storage_state=preservation` (conta continua autenticável).

---

## Estado de armazenamento

| Estado | Comportamento |
|--------|---------------|
| `normal` | Uploads OK se couber |
| `near_limit` | UX aviso (M.5) |
| `at_limit` | Bloquear ops que **aumentam** bytes; permitir login, view, edit texto, delete, export, gerir conta/plano |
| `preservation` | ≤50 MB “visível/utilizável”; excedente armazenado mas oculto; user pode trocar seleção; renovar restaura |
| `frozen` (conta) | Status de conta `freeze` — eixo separado; dados operacionais purgados após `.etr` |

Seleção automática se usuário não escolher (produto): ocultar **mais recentes** → depois **maiores** → depois **mais antigos**.  
Implementação futura: ordenação determinística por `(created_at DESC, byte_size DESC, id)` sobre objetos elegíveis — **não** implementar em M.0.

---

## Arquivo (objeto contabilizado)

```text
storage_asset (conceitual — pode ser tabela nova ou colunas)
  id
  billing_space_id         # quem paga o byte
  owner_pessoa_id
  bucket                   # fotos
  object_path              # usuario_X/app_mobile/...
  byte_size
  mime
  content_kind             # memoria_foto|memoria_video|avatar|memorial|contribuicao|...
  content_ref              # FK polimórfica (memoria_id, etc.)
  visibility_mode          # visible|preserved_hidden
  selected_for_free_quota  # bool na preservação
  checksum                 # futuro .etr / integridade
```

Campos de produto na UI de preservação: utilizado, limite, visível, preservado, disponível, seleção, liberar espaço, assinar, exportar `.etr`.

---

## `.etr` (mapa — sem formato binário)

**Exportar (candidatos):** pessoas do grafo do titular, relações, pets, memórias próprias + mídias owned, memoriais owned, cofre, quem_sou_eu, mensagens_futuro, permissões **como metadado**, autoria.

**Não exportar / cuidado:** senha_hash/salt, tokens push, secrets, dados de terceiros **owned por outros** (só referências), `auth.users` credentials.

**Remapeamento na importação:** novos `pessoas.id`; recriar FKs; arquivos re-uploadados sob novo prefixo; não reutilizar IDs de produção alheios.

**Integridade / criptografia / versionamento:** NÃO DETERMINADO nesta sprint (proibido definir algoritmo agora).

---

## Freeze (conta)

Fluxo futuro (produto): inativo >1 ano → gerar/validar `.etr` → apagar dados operacionais + Storage → status `freeze` → login permite restaurar via import.  
Retenção do `.etr` na plataforma: **não inventar prazo**.

Requisito prévio: atividade confiável (08_).

---

## Exclusão definitiva

Pedido explícito → oferta `.etr` (“Leve sua história com você”) → purge dados exclusivos + Storage + tokens → anonimizar/preservar refs onde terceiros dependem.  
Hoje: fluxo inexistente (09_).

---

## Enforcement

```text
Client (Flutter/Site) → checagem UX
Server (RPC/Edge + RLS reforçado) → checagem autoritativa de quota
Storage → preferir upload mediado / signed
```

Sem o server-side, planos pagos são honor system (11_).

---

## Diagrama lógico

```text
pessoas (auth)
    │ owner
    ▼
billing_space ── members ── pessoas
    │
    ├── plan + capacity + billing_state
    ├── storage_state + consumption
    └── storage_assets (1× por objeto)
            │
            ├──→ fotos/videos/avatares/...
            └── viewers via conteudo_permissoes (0 bytes extras)
```
