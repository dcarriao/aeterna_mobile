# R20 - Curador, sessoes e avatar de pets

Data da validacao: 2026-12-12

## Escopo

R20 fecha a persistencia transacional do Curador contextual e o contrato de
armazenamento para avatar de pets. O Web nao foi alterado. Os dados reais do
Douglas e da Mimi nao foram usados nas fixtures nem modificados.

## Backend implantado

Migrations aplicadas no projeto Supabase `zfpvfljmnlgsqiqdxmka`:

- `r20_curator_persistence` (`20261212201502`)
- `r20_pet_avatar_contract` (`20261212201609`)
- `r20_curator_context_fix` (`20261212202052`)
- `r20_multiple_memorial_sessions` (`20261212203212`)
- `r20_remove_session_uniqueness` (`20261212203441`)
- `r20_avatar_consumption_ledger_fix` (`20261212214653`)
- `r20_proposal_idempotency_fix` (`20261212215455`)

Edge Function `curator-ai`:

- estado: `ACTIVE`
- runtime version: `9`
- `verify_jwt`: `true`
- contrato: V7 de sessao transacional

## Contratos de sessao

### `curador_criar_sessao`

```sql
curador_criar_sessao(
  p_titulo text default null,
  p_contexto_inicial text default '',
  p_data_evento date default null,
  p_pessoas jsonb default '[]'::jsonb,
  p_memoria_id bigint default null,
  p_memorial_id bigint default null
) returns bigint
```

Autorizacao: somente usuario autenticado; `p_memorial_id` precisa ser acessivel
ao usuario. A sessao fica ligada ao usuario autenticado e, quando informado,

### `curator_listar_sessoes`

```sql
curator_listar_sessoes(
  p_memorial_id bigint,
  p_limit integer default 20,
  p_before timestamptz default null
) returns table(...)
```

Lista somente sessoes do Memorial pertencentes ao usuario autenticado, com
limite entre 1 e 100 e cursor temporal anterior.

### `curator_obter_sessao`

```sql
curator_obter_sessao(p_sessao_id bigint) returns jsonb
```

Retorna a sessao somente ao proprietario.

### `curator_sessao_contexto`

```sql
curator_sessao_contexto(p_sessao_id bigint) returns jsonb
```

Retorna sessao, mensagens persistidas e `curator_memorial_context`. Exige
propriedade da sessao e acesso ao Memorial.

### `curator_listar_mensagens_page`

```sql
curator_listar_mensagens_page(
  p_sessao_id bigint,
  p_limit integer default 50,
  p_before_id bigint default null
) returns table(...)
```

Pagina mensagens em ordem reversa por id, limitada a sessoes do proprietario.

### `curador_salvar_mensagem`

```sql
curador_salvar_mensagem(
  p_sessao_id bigint,
  p_role text,
  p_conteudo text,
  p_tipo text default null,
  p_chave_idempotencia text default null
) returns bigint
```

Aceita apenas `user`, `assistant` e `system`. A chave de idempotencia e unica
por sessao. Mensagens humanas recebem `autor_id` do usuario autenticado.

### `curator_begin_operation`

```sql
curator_begin_operation(
  p_sessao_id bigint,
  p_chave_idempotencia text,
  p_conteudo text
) returns jsonb
```

Cria ou recupera uma operacao. A mesma chave na mesma sessao nunca cria duas
mensagens humanas. Operacoes em processamento ficam bloqueadas por janela de
retomada; operacoes concluidas retornam o mesmo id.

### `curator_persist_ai_response`

```sql
curator_persist_ai_response(
  p_operation_id bigint,
  p_conteudo text,
  p_proveniencia text default 'curator-ai'
) returns jsonb
```

Disponivel somente para `service_role`. Persiste uma unica resposta `assistant`
com proveniencia e muda a operacao para `processamento_pendente`.

### `curator_register_operation_result`

```sql
curator_register_operation_result(
  p_operation_id bigint,
  p_fact text,
  p_evidencias text default null,
  p_fontes jsonb default '[]'::jsonb,
  p_perguntas jsonb default '[]'::jsonb,
  p_lacunas jsonb default '[]'::jsonb,
  p_duplicidades jsonb default '[]'::jsonb,
  p_contradicoes jsonb default '[]'::jsonb
) returns jsonb
```

Disponivel somente para `service_role`. Cria ou atualiza a proposta por
`operacao_id` sem depender de inferencia de indice parcial. Sem fato, conclui a
operacao; com fato, cria uma proposta `pendente` ligada ao autor e a operacao.

### `curator_mark_operation_failure`

```sql
curator_mark_operation_failure(
  p_operation_id bigint,
  p_error_code text,
  p_retryable boolean default true
) returns jsonb
```

Disponivel somente para `service_role`. Estados possiveis: `falha_recuperavel`
ou `falha_definitiva`; a retomada usa a mesma chave de idempotencia.

## Contrato da Edge Function

Endpoint: `POST /functions/v1/curator-ai` com JWT de usuario autenticado.

Payload de sessao:

```json
{
  "session_id": 123,
  "operation_key": "client-generated-unique-key",
  "content": "mensagem humana",
  "model": "gpt-4o-mini",
  "max_tokens": 900
}
```

Resposta normal inclui `operation_id`, `session_id`, ids das mensagens,
`response`, `raw_response`, `state` e `proposal_id`. O JSON do LLM aceita
`proposta_biografica` como texto ou objeto (`texto`, `acontecimento`, `fact`,
`descricao`, opcionalmente `ano`); o backend normaliza o objeto para texto antes
da persistencia.

O contexto autorizado inclui Memorial, pessoa canonica, participantes,
relacionamentos, memorias autorizadas, contribuicoes aprovadas, enriquecimentos
aprovados, conhecimento aprovado e historico da conversa. A associacao
`memoria_memoriais` nao substitui as regras de visibilidade e permissao das
memorias.

## Contrato do avatar de pet

### Reserva

```sql
billing_reserve_storage(
  p_idempotency_key text,
  p_bucket_id text,
  p_object_path text,
  p_reserved_bytes bigint,
  p_ttl_seconds integer default 900
) returns billing_storage_reservations
```

Deve ser chamada com JWT do proprietario. O caminho da fixture usa o padrao
`usuario_<pessoa_id>/app_mobile/...`; nao e uma identidade de usuario, apenas
um caminho de armazenamento legado.

### Upload

1. Reservar bytes com chave idempotente.
2. Fazer upload para `storage.objects` no bucket `fotos` usando o JWT do
   proprietario.
3. Chamar `associar_avatar_pet` com a reserva, caminho e tamanho real.
4. Somente depois da associacao usar URL assinada para leitura.

### `associar_avatar_pet`

```sql
associar_avatar_pet(
  p_pet_id bigint,
  p_reservation_id bigint,
  p_bucket_id text,
  p_object_path text,
  p_actual_bytes bigint,
  p_content_type text default null
) returns jsonb
```

Autorizacao: usuario autenticado que criou o pet ou tutor confirmado na
relacao `PET_DE`. Exige bucket `fotos`, reserva ativa do mesmo proprietario e
objeto existente com o mesmo `auth.uid()`. A associacao atualiza
`pessoas.foto_perfil`, confirma a reserva e registra o objeto no ledger.

O consumo do espaco e recalculado pela soma dos objetos do proprio espaco.
Isso evita drift em substituicoes, retries e conflitos.

Falha em qualquer etapa nao altera a referencia anterior. O objeto antigo nao
e removido automaticamente durante substituicao.

### `remover_avatar_pet`

```sql
remover_avatar_pet(p_pet_id bigint) returns jsonb
```

Remove somente a referencia `foto_perfil`; a exclusao fisica do objeto exige
uma rotina de storage separada e autorizada.

## Evidencias autenticadas

### Avatar

Runner: `scripts/r20_avatar_fixture.ps1`

Execucao final: `a662cd2cde7d4dbcabe31e1994e014ae`

- reserva e upload: aprovado;
- associacao ao pet canonico: aprovado;
- URL assinada e download de 68 bytes: aprovado;
- substituicao: aprovada, referencia anterior preservada;
- objeto ausente: bloqueado, referencia anterior preservada;
- terceiro sem autorizacao: bloqueado;
- ledger: 2 objetos, 136 bytes, consumo do espaco 136 bytes;
- limpeza: pet, espaco, reservas, objetos e identidades Auth da fixture
  removidos.

### Proposta biografica

Runner: `scripts/r20_proposal_fixture.ps1`

Execucao final: `dbc4a60657e344bd880881319b34a6fa`

Fixture usou Memorial sintetico, nunca Douglas. O LLM identificou o fato
inedito sobre a oficina de madeira em 1987; a proposta foi criada como
`pendente`, com `proposto_por` igual ao participante e `operacao_id` ligado.

- criacao semantica: aprovada, proposal id 13;
- mesma chave repetida: um registro e mesmo proposal id;
- aprovacao por terceiro: bloqueada;
- aprovacao pelo proprietario: aprovada;
- nova sessao: conhecimento aprovado disponivel;
- duas requisicoes concorrentes da mesma operacao: uma operacao, uma mensagem
  humana e uma resposta assistant persistida.
- limpeza: Memorial, sessoes, proposta, pessoas e identidades Auth removidos.

Uma tentativa anterior revelou dois defeitos reais e foi corrigida: o parser
aceitava apenas proposta textual e o RPC usava `ON CONFLICT` incompatível com
indice parcial. Ambos foram corrigidos antes da evidencia final.

## Criterios ja cobertos anteriormente

As evidencias P0 anteriores permanecem validas e nao foram repetidas: isolamento
de sessoes independentes, recuperacao apos falha do LLM, preservacao da
mensagem humana, idempotencia basica e recuperacao de historico. A fixture final
acima acrescenta a concorrencia real da mesma chave e a reabertura com
conhecimento aprovado.

## Mobile

`CuradorSessaoService` usa as RPCs de sessao e paginacao R20, preservando o
fluxo legado quando a sessao nao informa Memorial. `PessoaRepository` e
`NovaPetScreen` usam o contrato de quota/avatar e mantem a referencia anterior
em falhas. Nenhum build foi gerado e a versao continua `1.0.0+82`.

## Encaminhamento para o Chat Web

1. Consumir `curador_criar_sessao` com `p_memorial_id` para cada conversa
   contextual de Memorial.
2. Enviar `session_id`, `operation_key` estavel por tentativa e `content` para
   `curator-ai`; nao inserir mensagens ou propostas diretamente no banco.
3. Tratar `202`/estado em andamento como processamento pendente e permitir
   retry com a mesma chave.
4. Exibir proposta somente quando `proposal_id` existir e consultar o estado
   antes de permitir aprovacao.
5. Aprovar somente via `aprovar_proposta_biografia` autenticado como dono do
   Memorial.
6. Para avatar, seguir a sequencia reserva -> upload -> associacao -> URL
   assinada; nunca gravar `foto_perfil` diretamente.
7. Nao assumir que `memorial_pessoas` concede leitura de memorias; aplicar as
   permissoes e visibilidade de cada memoria.

## Limites

- A validacao foi autenticada e executada contra producao Supabase, mas nao
  substitui teste visual em dispositivo.
- Nenhum build, alteracao Web, recuperacao historica ou rotina destrutiva foi
  executado.
