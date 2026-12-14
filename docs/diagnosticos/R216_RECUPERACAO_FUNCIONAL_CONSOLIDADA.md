# R21.6 - Recuperação funcional consolidada

Data: 2026-12-14
Branch de integração: Mobile `master` `0081635`, Edge `curator-ai` V20

## Estado da execução

As frentes possíveis sem alteração do Web, Auth, RLS ou migrations foram
implementadas e testadas localmente. A V20 não foi publicada novamente.

As frentes que dependem de RPC/DDL ausente foram deixadas explicitamente
bloqueadas, sem criar uma implementação falsa ou alterar o banco remoto fora do
escopo autorizado.

## Curador: continuidade contextual

Implementado em `supabase/functions/curator-ai`:

- conhecimento acumulado agora é reconstruído a partir de:
  - contexto persistido;
  - conhecimento aprovado do Memorial;
  - respostas anteriores da IA que contenham `conhecimento`;
- uma nova operação narrativa não perde o conhecimento anterior quando o RPC
  atualiza `contexto_atual` com `[GERAR_NARRATIVA]`;
- o merge continua ignorando objetos vazios e campos omitidos;
- correções explícitas continuam substituindo fatos anteriores;
- o contrato de perguntas agora classifica acontecimento, hábito, personalidade,
  relacionamento, ação, sentimento, opinião, hipótese, ironia e correção;
- instruções para não generalizar acontecimentos pontuais e não tratar ironia
  como fato foram adicionadas ao contrato de compreensão, sem alterar o modelo
  de perguntas ou criar chamada adicional;
- o contrato narrativo preserva acontecimento central, perspectiva,
  participantes, ações e emoções efetivamente relatadas;
- metadados administrativos, críticas e lacunas continuam fora da narrativa.

Isso trata a classe dos incidentes Coca/Goob e Morumbi no ponto de construção e
recuperação do contexto, não por regras específicas para nomes ou memórias.

## Comparação de modelos

Não foi executada chamada paga. A credencial OpenAI não está disponível no
processo local e não foi solicitada pelo chat.

Foi preparado um único comando local que:

- lista modelos disponíveis via `--list-models`;
- exige IDs explícitos, sem presumir disponibilidade;
- usa conversas completas sintéticas, não somente fatos estruturados;
- usa exatamente as mesmas mensagens para todos os modelos;
- mede fidelidade proxy, continuidade, ações, perspectiva, correções,
  metadados, latência, tokens, chamadas e custo;
- usa preços oficiais registrados em
  `scripts/fixtures/r216_openai_standard_prices.json`.

Arquivos:

- `scripts/fixtures/r216_curator_complete_conversations.json`
- `scripts/fixtures/r216_openai_standard_prices.json`
- `scripts/r216_curator_model_comparison.mjs`
- `scripts/r216_curator_model_comparison.ps1`

Comando, sem executar automaticamente:

```powershell
$secure = Read-Host "OPENAI_API_KEY" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $env:OPENAI_API_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
  .\scripts\r216_curator_model_comparison.ps1 --list-models
  .\scripts\r216_curator_model_comparison.ps1 `
    --fixture .\scripts\fixtures\r216_curator_complete_conversations.json `
    --models gpt-5.4-mini,gpt-5.4 `
    --repeats 1 `
    --prices .\scripts\fixtures\r216_openai_standard_prices.json
}
finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
  Remove-Item Env:OPENAI_API_KEY -ErrorAction SilentlyContinue
}
```

A escolha definitiva de modelo permanece pendente da execução e aprovação do
proprietário. Nenhum modelo de produção foi substituído.

Para oito cenários e dois modelos com `--repeats 1`, a previsão é `16` chamadas
pagas no modo narrativo, `8` por modelo. No modo `--interactive`, cada turno de
usuário é uma chamada de atualização de conhecimento e há uma chamada final por
cenário, totalizando `48` chamadas, `24` por modelo. O resultado contém
`expected_calls`, `actual_calls`, `total_cost_usd` e resumo por modelo.

Os preços Standard registrados em
`scripts/fixtures/r216_openai_standard_prices.json` são `gpt-5.4-mini`
`$0.75/$4.50` e `gpt-5.4` `$2.50/$15.00` por 1M tokens de entrada/saída.
Com aproximação local de 4 caracteres por token e o limite de `900` tokens de
saída, o teto estimado do modo narrativo é aproximadamente `$0.0333` para
`gpt-5.4-mini`, `$0.1110` para `gpt-5.4` e `$0.1443` no total. O custo real
depende dos tokens retornados pela API. No modo interativo, a estimativa
equivalente é aproximadamente `$0.1000`, `$0.3335` e `$0.4335` no total.

O harness usa `max_completion_tokens` e omite `temperature` para a família
GPT-5. Modelos legados, quando solicitados explicitamente, usam o perfil
compatível com `max_tokens` e `temperature`.

## Etapa 3: enriquecimento biográfico

Confirmado por consulta somente leitura que o banco remoto possui:

- `curator_memorial_context`;
- `curator_memorial_history_pending`;
- `curator_memorial_history_item`;
- `registrar_curator_history_extraction`;
- `memorial_curator_history_processing`.

Implementado na migration aplicada
`20261214120000_r216_transactional_cycles.sql` e no Mobile:

- o registro do histórico usa `INSERT ... ON CONFLICT ... RETURNING` e retorna
  a proposta já existente quando uma corrida perde a disputa;
- o registro histórico mantém `proposta_id`, garantindo rastreabilidade
  atômica entre fonte, processamento e proposta;
- `fontes`, `perguntas_complementares`, `lacunas`, `duplicidades` e
  `contradicoes` são gravadas na mesma transação da proposta;
- a origem continua vinculada ao `source_key` e ao Memorial;
- nenhuma resposta da IA é tratada como fonte independente;
- aprovação exclusiva pelo proprietário somente revisa e congela a proposta;
- publicação explícita é uma operação separada e cria uma versão numerada;
- reversão cria nova versão e impede apagar uma publicação com versão mais nova.

Validação sintética preparada em `scripts/r216_transactional_fixture.mjs`:

- testa claim idempotente do mesmo `source_key`;
- testa uma única proposta e uma única publicação sob retry;
- testa que aprovação não altera a biografia;
- testa publicação, versão `1` e reversão;
- testa chamadas concorrentes do RPC de relacionamento.

O fixture não chama o LLM e usa somente um Memorial sintético. Foi executado
via `scripts/r216_transactional_fixture.mjs` no Session Pooler; a transação
terminou em `ROLLBACK`. Uma segunda execução concorrente em duas sessões
PostgreSQL confirmou o mesmo par idempotente.

## Etapa 4: relacionamentos

Implementado no Mobile e na migration:

- `PessoaRelacionamentoService.criar()` chama
  `criar_pessoas_relacionamento_transacional`;
- o RPC exige sessão autenticada e autorização por endpoint ou pessoa criada
  pelo ator;
- `pg_advisory_xact_lock` serializa o mesmo par durante a transação;
- índice único direcional impede duplicidades persistentes;
- estado parcial é completado na mesma transação;
- retry retorna as duas direções existentes;
- o catálogo fallback agora inclui `ENTEADO`, `PADRASTO` e `MADRASTA`.

O RPC não recebe `usuario_id` do cliente: grava o ator derivado de
`pessoa_autenticada_id()`. Nenhum relacionamento real foi reconstruído ou
alterado.

## Identidade e convites

Implementado:

- a tela de cadastro de pessoa não informa mais que o e-mail já possui conta;
- a lista de convites recebidos consulta tanto `usuario_destino_id` canônico
  quanto o e-mail do usuário autenticado;
- `aceitar_convite_familiar_transacional(bigint)` valida o destinatário,
  atualiza o convite, cria os dois vínculos e concede colaboração na mesma
  transação;
- o conteúdo-alvo só é concedido quando o remetente é proprietário do recurso;
- retries de convite aceito retornam `family_invitation_not_pending` sem novas
  escritas.

Convites de ativação, familiares, colaboração, comunidade e billing continuam
contratos distintos.

### Ativação oficial de conta

O contrato oficial de ativação/login é a Edge Function
`auth-identity-bridge`, não `aceitar_convite_familiar_transacional`.

Request:

```json
{
  "email": "string",
  "password": "string",
  "nome": "string opcional, obrigatório para e-mail inédito",
  "sobrenome": "string opcional, obrigatório para e-mail inédito"
}
```

Success `200` retorna `access_token`, `refresh_token`, `expires_in`,
`token_type`, `user_id` e `pessoa_id`.

Regras:

- e-mail inédito cria uma pessoa humana e uma identidade Auth;
- pessoa humana pendente sem credencial é ativada na mesma linha, mantendo o
  mesmo `pessoas.id`;
- pessoa com credencial legada é validada e vinculada/migrada para Auth;
- pet/non-human não é elegível para ativação humana; pessoa falecida, inativa,
  duplicidade de e-mail ou credencial inválida seguem o erro de autenticação
  existente e não criam uma segunda pessoa;
- ativação não insere `vinculos_familiares`,
  `pessoas_relacionamentos`, `conteudo_colaboradores` ou
  `conteudo_permissoes`;
- ativação nunca duplica a pessoa previamente cadastrada.

### Separação semântica

- **Ativação de conta:** `auth-identity-bridge`; vincula Auth à pessoa, sem
  permissões, vínculos familiares ou relações do grafo.
- **Convite familiar:** `convites_familiares`; o RPC transacional cria somente
  o vínculo bilateral autorizado.
- **Convite de colaboração:** no contrato atual, é um convite familiar com
  `tipo_conteudo_alvo`, `conteudo_id_alvo` e `papel_sugerido` previamente
  autorizados pelo remetente; o aceite concede somente esse conteúdo.
- **Compartilhamento de conteúdo:** `conteudo_permissoes`/
  `conteudo_colaboradores`; não cria conta, parentesco ou relação no grafo.

O Web não deve chamar o RPC familiar para ativar conta nem inferir permissão a
partir de `auth_user_id`, `situacao='ativo'` ou `pessoa_id`.

## Validação técnica

- `node --check` dos harnesses: passou.
- `deno check supabase/functions/curator-ai/index.ts`: passou.
- testes determinísticos de semântica: passaram.
- JSON das fixtures: válido.
- `flutter test --reporter compact`: passou.
- `flutter analyze`: sem erros bloqueantes; `336` avisos/informações existentes.
- `scripts/r216_transactional_fixture.mjs` via Session Pooler: passou.
- concorrência em duas sessões PostgreSQL: passou.
- nenhum benchmark pago executado;
- nenhuma chamada OpenAI executada nesta frente;
- nenhuma memória, conversa ou memorial real alterado;
- migrations `r216_transactional_cycles` e `r216_revert_whitespace_fix` aplicadas
  pela Management API e verificadas pelo Pooler;
- a Edge V20 em produção permanece inalterada; as alterações experimentais de
  `curator-ai` não fazem parte deste commit no `master`;
- R22 não aplicada;
- V20 não substituída.

## Handoff Mobile -> Web

O Web deve consumir estes contratos:

- sessões: `curador_criar_sessao`, `curator_begin_operation`,
  `curator_sessao_contexto` e `curator-ai`;
- histórico: `curator_memorial_history_bundle`,
  `curator_memorial_history_pending` e `curator_memorial_history_item`;
- propostas: `proposal_id`, aprovação, revisão, publicação e reversão pelos
  RPCs oficiais;
- relacionamentos: `listar_tipos_relacionamento_autenticado()` retorna
  `setof tipos_relacionamento`; criação usa
  `criar_pessoas_relacionamento_transacional(p_pessoa_a_id, p_pessoa_b_id,
  p_tipo, p_tipo_inverso, p_relacao_a_para_b, p_relacao_b_para_a,
  p_confirmado, p_observacoes, p_data_inicio, p_data_fim)` e retorna JSON com
  `id_direta`, `id_inversa`, `pessoa_a_id`, `pessoa_b_id` e `created_by`;
- convites: `aceitar_convite_familiar_transacional(p_convite_id)` retorna JSON
  com `convite_id`, `status`, `usuario_origem_id`, `usuario_destino_id` e
  `conteudo_concedido`;
- histórico: `registrar_curator_history_extraction(p_memorial_id,
  p_source_key, p_source_role, p_source_person_id, p_fact, p_resultado,
  p_status)` retorna `proposal_id`, `status`, `source_key` e
  `already_processed`.

Erros contratuais principais: `authenticated_session_required`,
`memorial_owner_required`, `relationship_authorization_required`,
`family_invitation_recipient_required`, `family_invitation_not_pending`,
`proposal_not_pending`, `proposal_not_approved` e
`newer_biography_version_exists`.

O Web não deve inserir mensagens, propostas, vínculos ou aceite de convite
diretamente em múltiplas chamadas para substituir RPCs transacionais ausentes.

## Estado operacional

1. As migrations estão aplicadas no projeto Supabase.
2. O fixture transacional e a corrida concorrente foram executados sem dados
   persistentes.
3. A comparação de modelos continua separada e requer a credencial OpenAI no
   processo.

O ciclo funcional está implementado, versionado e aplicado. A Edge V20 em
produção não foi republicada; o código Edge experimental permanece somente
nesta branch.
