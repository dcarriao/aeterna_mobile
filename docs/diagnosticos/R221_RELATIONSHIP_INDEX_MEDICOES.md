# R22.1 - Indices de relacionamentos

Data: 2026-12-13

## Escopo

Foi executada somente a primeira intervencao do diagnostico de desempenho:

- `pessoas_relacionamentos(pessoa_a_id)`
- `pessoas_relacionamentos(pessoa_b_id)`

Nao foram alterados RLS, policies, funcoes, Storage, Curador, Web ou dados
historicos. A migration R22 suspensa
`20261213020000_r22_curator_semantic_contract.sql` permaneceu local, nao
rastreada e nao foi aplicada nem staged.

## Migration

Arquivos versionados:

- `supabase/migrations/20261213023000_r221_relationship_indexes.sql`
- `supabase/migrations/20261213023000_r221_relationship_indexes_rollback.sql`

Migration aplicada no Supabase:

```text
20261213034510_r221_relationship_indexes
```

A migration contem exclusivamente os dois `create index if not exists`. O
rollback contem exclusivamente os dois `drop index if exists`.

## Fixture autenticada

Runner:

```text
scripts/r221_relationship_index_benchmark.ps1
```

Execucao: `1356c1fb25f742389b90e6d7bb3234d3`.

A fixture criou temporariamente, usando Auth real e JWT legitimo:

- 1 identidade autenticada;
- 320 pessoas sinteticas sem `criado_por_id`;
- 320 relacionamentos sinteticos, todos ligados ao usuario autenticado;
- mesmas URLs, mesmos IDs e mesmo JWT antes e depois da migration;
- 15 requisicoes autenticadas por consulta em cada fase.

A fixture foi removida ao final. A verificacao posterior confirmou zero
pessoas sinteticas e zero relacionamentos sinteticos restantes.

## Baseline e pos-migration

As requisicoes retornaram HTTP 200 e os mesmos tamanhos de resposta:

| Operacao | Antes mediana | Depois mediana | Variacao | Antes maximo | Depois maximo |
|---|---:|---:|---:|---:|---:|
| Pessoas por `id in (...)` | 561,57 ms | 464,14 ms | -17,35% | 969,03 ms | 1.056,41 ms |
| Relacionamentos por `pessoa_a_id OR pessoa_b_id` | 336,62 ms | 359,77 ms | +6,88% | 710,04 ms | 554,00 ms |

Esses tempos sao latencia ponta a ponta da requisicao autenticada, incluindo
rede, PostgREST e serializacao. Nao sao tempo puro de PostgreSQL.

O ganho nao e consistente o suficiente para atribuir melhora funcional aos
indices: uma mediana caiu, a outra subiu, e os maximos oscilaram em sentidos
opostos.

## Planos

Consulta autenticada de relacionamentos, reproduzida com `EXPLAIN ANALYZE`
seguro sobre a mesma fixture:

| Fase | Plano | Linhas retornadas | Linhas examinadas/removidas | Execucao SQL |
|---|---|---:|---:|---:|
| Antes | `Seq Scan` | 320 | 402, sendo 82 removidas | 0,281 ms |
| Depois | `Seq Scan` | 320 | 402, sendo 82 removidas | 0,286 ms |

A consulta solicitava 320 de aproximadamente 402 linhas. O PostgreSQL
corretamente preferiu varrer a tabela pequena em vez de fazer duas buscas por
indice e combinar os resultados. O plano nao comprova deficiencia dos indices.

Consulta de pessoas por 320 IDs:

| Fase | Plano | Linhas retornadas | Linhas removidas | Execucao SQL |
|---|---|---:|---:|---:|
| Antes | `Seq Scan` | 320 | 69 | 0,275 ms |
| Depois | `Seq Scan` | 320 | 69 | 0,260 ms |

Essa consulta nao depende dos novos indices; o `Seq Scan` tambem e esperado
porque a fixture seleciona a maior parte das linhas sinteticas.

## Utilizacao dos indices

Depois da migration, `pg_stat_user_indexes` registrou:

| Indice | `idx_scan` | `idx_tup_read` | `idx_tup_fetch` |
|---|---:|---:|---:|
| `pessoas_relacionamentos_pessoa_a_idx` | 60 | 0 | 0 |
| `pessoas_relacionamentos_pessoa_b_idx` | 60 | 19.200 | 9.600 |

Os indices foram utilizados por outras consultas autenticadas de autorizacao
e relacionamento. A consulta ampla do benchmark continuou usando `Seq Scan`,
por seletividade baixa. Portanto, a migration esta operacional, mas nao
melhora essa consulta especifica.

## Permissoes

Snapshots autenticados antes e depois confirmaram as mesmas policies em:

- `public.pessoas`
- `public.pessoas_relacionamentos`

Nenhuma policy, funcao de autorizacao ou grant foi alterado.

## Conclusao

Os indices foram aplicados e sao reversiveis. A medicao reproduzivel nao
demonstrou ganho mensuravel e consistente na consulta ampla escolhida. O
resultado confirma a ressalva do diagnostico: `Seq Scan` e adequado quando a
tabela e pequena ou quando a consulta retorna grande parte das linhas.

Nao e correto declarar a lentidao resolvida com esta intervencao isolada. O
proximo gargalo deve ser investigado separadamente, sem remover estes indices,
com consultas de menor seletividade e instrumentacao do caminho real do Web.
