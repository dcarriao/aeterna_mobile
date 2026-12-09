# Sprint M.2 - Medicao e reconciliacao do armazenamento

## Escopo executado

Esta sprint inventaria metadados de `storage.objects`, associa referencias do
conteudo operacional ao objeto fisico e consolida bytes por espaco. Nenhum
arquivo foi baixado, removido ou alterado. A medicao usa bytes decimais e o
tamanho registrado em `storage.objects.metadata->>'size'`.

O mecanismo e administrativo/server-side: as tabelas de auditoria e as funcoes
de reconciliacao nao recebem acesso de `anon` ou `authenticated`; nao foram
criadas policies permissivas. RLS esta habilitada nas tabelas novas e nas
tabelas comerciais utilizadas pela medicao.

## Arquitetura

- `billing_storage_inventory_runs`: uma execucao auditavel, com estado,
  contagens, bytes atribuidos, bytes nao atribuidos e erros.
- `billing_storage_object_refs`: referencias descobertas nas tabelas de
  conteudo, com origem, tipo e confianca de propriedade.
- `billing_storage_reconciliation_issues`: inconsistencias por execucao, sem
  armazenar nomes de pessoas no relatorio.
- `billing_storage_objects`: inventario canonico por UUID do objeto fisico,
  bucket e caminho; agora permite propriedade/espaco nulos para representar
  objetos nao atribuidos.
- `billing_storage_usage`: consolidacao por espaco, atualizada somente com
  objetos de propriedade confirmada.
- `billing_m2_initialize_free_spaces()`: cria espaco gratuito e membro owner
  somente para contas humanas elegiveis, de forma idempotente e concorrente.
- `billing_m2_reconcile_storage()`: executa descoberta de referencias,
  inventario, issues e consolidacao em uma execucao reprocessavel.

O UUID de `storage.objects.id` e a chave de idempotencia. `owner_id`/`owner`
do Storage nao e usado como identidade canonica.

## Propriedade e elegibilidade

Uma propriedade foi considerada confirmada somente quando uma referencia de
conteudo aponta para um `pessoas.id` nao nulo. Foram consideradas referencias
de `fotos.usuario_id`, `videos.usuario_id`, `memoriais.usuario_id` e
`contribuicoes.usuario_dono_id` (com fallback apenas quando existente). Fotos
de perfil em `pessoas` nao transferem propriedade para a pessoa fotografada,
pois o upload pode ter sido feito por outro usuario.

Compartilhamento nao cria uma segunda cobranca: cada objeto fisico aparece uma
vez, mesmo quando ha varias referencias. Caminhos com prefixo de usuario nao
sao suficientes para resolver propriedade.

Uma conta elegivel para inicializacao e uma linha `pessoas` com:

- `tipo='humano'`;
- `situacao='ativo'`;
- `falecido=false`;
- `merged_into_id is null`;
- pelo menos um marcador de autenticacao legado ou atual:
  `auth_user_id`, `auth_id` ou `senha_hash`.

Assim, familiares pendentes, falecidos, pets, registros mesclados e pessoas
sem marcador de conta nao recebem espaco comercial nesta fase.

## Inventario live agregado

Consulta realizada em 2026-12-09 no projeto `zfpvfljmnlgsqiqdxmka`:

| Medida | Resultado |
|---|---:|
| Buckets existentes | 3 (`fotos`, `perfis`, `videos`) |
| Objetos fisicos identificados | 58 |
| Bytes fisicos identificados | 163.437.084 (163,44 MB) |
| Objetos com tamanho conhecido | 58 |
| Bytes atribuidos com propriedade confirmada | 97.299.735 (97,30 MB) |
| Objetos atribuidos | 38 |
| Objetos sem atribuicao segura | 20 |
| Bytes sem atribuicao segura | 66.137.349 (66,14 MB) |
| Contas elegiveis | 7 |
| Espacos gratuitos inicializados | 7 |
| Membros owner ativos criados/confirmados | 7 |
| Linhas de `billing_storage_usage` | 7 |
| Espacos acima de 50.000.000 bytes | 1 |

Distribuicao fisica:

| Bucket | Objetos | Bytes |
|---|---:|---:|
| `fotos` | 57 | 162.327.373 |
| `videos` | 1 | 1.109.711 |

O bucket `perfis` existe, mas nao tinha objetos no inventario. Dados relacionais
do PostgreSQL nao foram incluidos na quota.

## Inconsistencias

Na execucao mais recente (`run_id=4`), foram registradas 27 ocorrencias:

| Codigo | Quantidade |
|---|---:|
| `orphan_object` | 12 |
| `missing_object` | 7 |
| `duplicate_reference` | 1 |
| `unresolved_owner` | 7 |
| `ambiguous_owner` | 0 |
| `missing_size` | 0 |
| `missing_space` | 0 |
| `unsupported_bucket` | 0 |

`orphan_object` significa objeto sem referencia operacional descoberta. E
`missing_object` significa referencia persistida sem objeto correspondente.
Nenhum objeto foi excluido. A existencia de inconsistencias impede declarar
reconciliacao completa; somente 38 objetos foram usados na consolidacao.

## Migrations aplicadas

- `sprint_m2_storage_reconciliation_20261209`: estruturas, normalizacao de
  referencias, inicializacao idempotente e funcao de reconciliacao.
- `sprint_m2_storage_reconciliation_fix_20261209`: corrige a chave unique do
  inventario para suportar `ON CONFLICT (storage_object_id)`; valores nulos
  continuam permitidos para linhas legadas nao inventariadas.
- `sprint_m2_storage_reconciliation_security_20261209`: habilita RLS nas tres
  tabelas de auditoria M.2.

As migrations foram aplicadas atomicamente pela Management API. A migration M.1
nao foi reaplicada nem modificada.

## Reprocessamento e validacoes

A funcao foi executada tres vezes com sucesso apos a migration/fix: runs 2, 3
e 4. Runs 3 e 4 produziram os mesmos 58 objetos, 163.437.084 bytes, 38
objetos/97.299.735 bytes atribuidos e 20 objetos/66.137.349 bytes nao
atribuidos. A tabela de inventario manteve 58 linhas e 58 UUIDs distintos;
nao houve duplicacao por reprocessamento. Os runs anteriores permanecem como
historico auditavel.

Validacoes efetivamente executadas:

- leitura live de buckets e colunas reais de `storage.objects`;
- contagem e soma de bytes sem download;
- referencias existentes e referencias sem objeto;
- objetos orfaos, duplicidades e proprietarios nao resolvidos;
- inicializacao de contas elegiveis e membro owner;
- consolidacao de `billing_storage_usage`;
- RLS habilitada nas tabelas M.2 e M.1 relevantes;
- ausencia de grants para `anon` e `authenticated` nas tabelas comerciais;
- ausencia de grants de execucao das funcoes M.2 para `public`, `anon` e
  `authenticated`;
- repeticao idempotente da reconciliacao.

Nao foi executado build, teste Flutter ou alteracao no aplicativo, conforme o
escopo da sprint. A ausencia de bloqueio de upload e de alteracao de politica
preexistente foi verificada estaticamente pela migration e pelo diff aplicado;
nao e uma simulacao completa de todos os fluxos do Storage.

## Limitacoes e dependencias

- O site pode possuir referencias/fluxos nao presentes no mobile auditado.
- Fotos de perfil e objetos somente identificados por caminho permanecem sem
  propriedade confirmada quando a linha de conteudo nao prova o autor.
- A funcao nao usa `storage.objects.owner_id` por ele nao ser a identidade
  canonica `pessoas.id`.
- Reconciliacao de referencias URL-encoded ou de buckets nao padronizados pode
  exigir normalizador adicional.
- A inicializacao de espacos nao implementa cobrança, bloqueio, preservacao ou
  selecao de objetos.

## M.2.R - Reconciliação do armazenamento legado

### Causas investigadas

- Uma referencia duplicada apontava para o mesmo objeto fisico a partir de um
  memorial e de uma foto de pessoa. A referencia do memorial tinha proprietario
  comprovado; a referencia da foto de pessoa nao tinha. A regra anterior
  exigia proprietario em todas as referencias e deixou o objeto sem atribuicao.
- As sete referencias sem objeto usavam formatos historicos: separadores
  invertidos de Windows e, em alguns casos, o nome do bucket embutido no valor.
  O normalizador foi corrigido para canonicalizar esses formatos. Depois da
  canonicalizacao, os sete caminhos continuaram sem correspondencia em
  `storage.objects`; sao referencias para objetos efetivamente ausentes, nao
  apenas diferencas de codificacao.
- Os objetos restantes sem atribuicao incluem caminhos legados e objetos sem
  referencia operacional atual. O mapeamento legado existente nao foi usado
  como prova suficiente de propriedade, pois o caminho historico nao identifica
  inequivocamente o proprietario canonico.
- Quatro objetos legados possuem metadata `text/plain` apesar de extensoes de
  imagem. Isso indica metadata inconsistente, mas nao prova arquivo tecnico,
  derivado ou descartavel; permanecem contabilizados como objetos fisicos sem
  atribuicao quando nao ha referencia de conteudo.

### Correcoes implementadas

- A funcao de reconciliacao agora aceita uma propriedade confirmada quando ha
  uma unica pessoa proprietaria nas referencias, mesmo que outra referencia do
  mesmo objeto nao tenha proprietario. Isso preserva a evidencia forte e nao
  infere propriedade por nome ou caminho.
- O normalizador agora converte `\\` para `/`, reconhece prefixos de buckets
  conhecidos e remove o prefixo do bucket antes da comparacao com Storage.
- A reconciliacao continua idempotente, sem alterar referencias operacionais,
  objetos Storage ou dados de conteudo.

### Migrations incrementais aplicadas

- `sprint_m2r_confirmed_reference_20261209`: ajusta a regra de propriedade
  comprovada e preserva o historico da funcao base.
- `sprint_m2r_legacy_path_normalization_20261209`: canonicaliza referencias
  legadas com separadores e prefixos de bucket.

### Comparativo antes e depois

| Medida | Baseline M.2 | M.2.R | Variacao |
|---|---:|---:|---:|
| Objetos fisicos | 58 | 58 | 0 |
| Bytes fisicos | 163.437.084 | 163.437.084 | 0 |
| Objetos atribuidos | 38 | 39 | +1 |
| Bytes atribuidos | 97.299.735 | 103.496.986 | +6.197.251 |
| Objetos nao atribuidos | 20 | 19 | -1 |
| Bytes nao atribuidos | 66.137.349 | 59.940.098 | -6.197.251 |
| Objetos sem tamanho | 0 | 0 | 0 |
| Espacos acima de 50 MB | 1 | 1 | 0 |

O objeto recuperado foi contado uma unica vez, apesar da referencia duplicada.
Nao foram identificados arquivos tecnicos da plataforma com evidencia
suficiente para exclusao da quota: `technical_objects_confirmed = 0`.

### Inconsistencias remanescentes

Na execucao M.2.R mais recente (`run_id=8`):

| Codigo | Quantidade | Tratamento |
|---|---:|---|
| `orphan_object` | 12 | mantidos sem atribuicao |
| `missing_object` | 7 | referencias mantidas; objeto nao existe |
| `duplicate_reference` | 1 | referencia legitima para o mesmo objeto; nao duplica bytes |
| `unresolved_owner` | 7 | mantidos sem atribuicao |

Os 19 objetos pendentes representam 59.940.098 bytes fora da contabilizacao
individual. Isso pode afetar o enforcement futuro de qualquer conta que seja
proprietaria real de um desses objetos, portanto nao se deve usar essa medida
como base final de bloqueio ou cobrança individual.

### Validacao M.2.R

- Inventario fisico preservado: 58 objetos e 163.437.084 bytes.
- Inventario comercial preservado sem duplicacao: 58 linhas e 58 UUIDs
  distintos em `billing_storage_objects`.
- Consumo consolidado: 103.496.986 bytes em sete espacos.
- Idempotencia: runs 7 e 8 produziram os mesmos totais e as mesmas 27
  ocorrencias registradas.
- Nenhum objeto, referencia operacional ou dado de conteudo foi removido ou
  alterado.
- Nenhum privilégio operacional novo foi concedido a `anon` ou
  `authenticated`; as funcoes administrativas continuam restritas a
  `service_role`.

## Parecer para M.2.1

M.2.R reduziu o volume nao atribuido em 6.197.251 bytes, mas a reconciliacao
nao esta completa. M.2.1 deve priorizar a confirmacao de propriedade dos 12
orfaos, a decisao sobre os sete registros operacionais sem objeto e a auditoria
dos fluxos do site. Nao iniciar enforcement comercial nem M.3 com base nos
bytes ainda nao atribuidos.
