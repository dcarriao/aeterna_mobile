# Memorial: compartilhamentos e Curador

## Escopo e preservação

Esta entrega continua do commit `8e04bfb`, mantém a versão `1.0.0+82`, não
modifica o projeto Web, não retoma pagamentos, não gera build e não executa
rotinas destrutivas. O conteúdo histórico do Memorial de Douglas (`memorial_id`
`1`) não foi editado durante a validação.

## Compartilhamentos recuperados

O fluxo histórico do app armazenava os destinatários em
`contatos.memorial_id`. A auditoria encontrou, para o memorial 1, exatamente
quatro vínculos legados:

| contato legado | pessoa migrada | situação atual |
|---|---:|---|
| Alice | 6 | humano ativo, credencial legada existente |
| Beatriz Sofia Carrião | 10 | humano pendente, sem senha |
| Andrey Carrião | 11 | humano pendente, sem senha |
| Delaine | 12 | humano ativo, credencial existente |

O mapeamento foi conferido em `migracao_pessoas_map` (`contatos` 2, 4, 5 e 6
para pessoas 6, 10, 11 e 12). Alice não é uma pessoa sem conta: ela está
classificada como `pessoas.id=6`, `tipo=humano`, `situacao=ativo`, com
`_legacy_usuario_id=3` e credencial legada. `auth_user_id`/`auth_id` nulos
indicam que seu acesso ainda usa a ponte de identidade legada, não ausência de
conta.

Antes da recuperação havia somente um colaborador moderno para o memorial:
pessoa 8, papel `leitor`, concedido pelo proprietário pessoa 5. A migration
`20261211220000_restore_legacy_memorial_shares.sql` materializou somente os
quatro vínculos históricos ausentes em `conteudo_colaboradores`, usando os
dados existentes, sem reenviar convites e sem alterar `memorial_pessoas`.

Resultado auditado: cinco concessões de leitura para pessoas 6, 8, 10, 11 e
12, todas concedidas pelo proprietário 5. A operação foi idempotente e não
ampliou o conjunto histórico. A versão remota aplicada foi
`20261211213510_restore_legacy_memorial_shares`.

## Autorização

O acesso ao memorial continua sendo controlado por
`pessoa_pode_acessar_memorial(bigint)`, que aceita proprietário, pessoa
vinculada ou colaborador explícito. As políticas RLS da entrega anterior
continuam protegendo memoriais, vínculos, colaboradores e contribuições.

## Contrato de conversação

O histórico continua em `memoriais.conversa_curador`, com mensagens `role` e
`content`. A camada backend `curator_memorial_context(bigint)` agora recupera
também a pessoa canônica, relacionamentos confirmados, memórias formalmente
associadas, contribuições aprovadas e enriquecimentos vigentes. Conversas
antigas mantêm continuidade, mas informação ainda não aprovada não é tratada
como biografia consolidada.

`LegacyCuratorService.conversarMemorial` usa a mesma Edge Function existente,
sem chave OpenAI no aplicativo, com `context_mode='memorial'` e `memorial_id`.
O backend constrói os `messages` autorizados e envia o Chat Completions com
`model`, `temperature`, `max_tokens` e `response_format`.
O JSON esperado do LLM é:

```json
{
  "resposta": "...",
  "perguntas_complementares": ["..."],
  "lacunas": ["..."],
  "duplicidades": ["..."],
  "contradicoes": ["..."],
  "proposta_biografica": "... ou null",
  "evidencias": "... ou null",
  "fontes": ["turno:...", "autor:..."]
}
```

O colaborador conversa normalmente. Quando o LLM identifica informação nova
suficientemente clara, o app persiste automaticamente uma proposta; não é
necessário preencher um formulário para cada fato. Perguntas complementares
voltam para a conversa. Duplicidades, lacunas e contradições ficam associadas
à proposta para revisão.

## Edge Function

`supabase/functions/curator-ai/index.ts` continua sendo o único proxy de IA:

- exige `Authorization: Bearer <JWT>`;
- valida o usuário no Supabase Auth;
- resolve `pessoas.id` por `auth_user_id`/`auth_id`;
- aplica limite de 20 chamadas por minuto por pessoa;
- lê `OPENAI_API_KEY` somente no segredo da Edge Function;
- encaminha o payload para OpenAI e aplica timeout de 25 segundos.

Não foi criada integração OpenAI paralela nem credencial no app.

## Propostas e aprovação

As migrations remotas relevantes são:

- `20261211213510_restore_legacy_memorial_shares`;
- `20261211213757_memorial_biography_proposals`;
- `20261211214152_memorial_proposal_notifications`;
- `20261211215023_memorial_curator_intelligence`;
- `20261211215516_memorial_proposal_notification_flow`;
- `20261211220051_memorial_proposal_notification_idempotency`;
- `20261211220145_memorial_proposal_granular_revert_whitespace`.

Os quatro últimos nomes são as versões efetivamente registradas no histórico
remoto; os arquivos locais preservam os scripts correspondentes com timestamps
de origem da implementação.

`memorial_biography_proposals` guarda proposta, autor, evidências, fontes,
perguntas, lacunas, duplicidades, contradições, esclarecimentos, status e
avaliação. `memorial_biography_proposal_revisions` guarda o histórico das
edições, solicitações, respostas, aprovação, rejeição e reversão.

RPCs:

- `aprovar_proposta_biografia(bigint)`: somente proprietário; incorpora o
  trecho à biografia e registra o trecho aplicado;
- `rejeitar_proposta_biografia(bigint,text)`: somente proprietário;
- `editar_proposta_biografia(bigint,text,text)`: somente proprietário, antes da
  aprovação;
- `solicitar_esclarecimento_proposta(bigint,text)`: somente proprietário;
- `responder_esclarecimento_proposta(bigint,text)`: somente autor da proposta;
- `reverter_proposta_biografia(bigint)`: somente proprietário, remove apenas o
  trecho exato aprovado, preservando enriquecimentos posteriores.

A reversão não restaura a biografia inteira. Ela procura o `trecho_aplicado` e
remove somente a incorporação daquela proposta. Se o trecho não existir mais,
a operação falha sem alterar dados.

Informações pendentes, rejeitadas, em esclarecimento ou revertidas não entram
na biografia consolidada nem na lista de recordações aprovadas enviada ao LLM.

## Notificações

As triggers usam `notificacoes.tipo='atualizacao_conteudo'` e registram:

- nova proposta para o proprietário;
- proposta aprovada ou rejeitada para o autor;
- solicitação e resposta de esclarecimento;
- edição da proposta;
- reversão da incorporação.

## Validação

Validações executadas:

- auditoria SQL somente leitura dos quatro vínculos históricos;
- confirmação SQL das cinco concessões atuais;
- migrations e RPCs aplicadas remotamente;
- teste sintético do contrato JSON de extração do Curador;
- `flutter analyze`: 0 erros, com warnings/info preexistentes;
- testes dos widgets de autenticação atualizados para não simular login remoto;
- testes do modelo estruturado de turno do Curador.

Uma chamada real ao LLM não foi executada nesta máquina porque não há sessão
JWT nem variáveis de execução (`SUPABASE_ANON_KEY`, `OPENAI_API_KEY` ou token
de usuário) disponíveis no ambiente. Portanto, não há evidência de API real ou
homologação física nesta entrega; o teste sintético não é apresentado como
substituto.

## Critérios de aceite para o Chat Web

- usuários autorizados recuperam os compartilhamentos históricos sem convite
  duplicado;
- Alice é tratada como pessoa ativa com ponte legada, não como pessoa sem conta;
- conversa contextual recupera biografia, recordações aprovadas e histórico;
- conversa gera perguntas, lacunas, duplicidades, contradições e proposta
  estruturada sem formulário obrigatório;
- somente o proprietário aprova, rejeita, edita, esclarece e reverte;
- cada proposta mantém autor, fontes e histórico de decisões;
- aprovação alimenta conversas posteriores;
- reversão remove apenas o enriquecimento aprovado correspondente;
- pendências e rejeições nunca alimentam o contexto biográfico consolidado;
- usuário não autorizado não consegue listar, propor ou aprovar via RLS/RPC;
- notificações usam o contrato existente de `notificacoes`.

## Limitações efetivas

- A chamada real ao LLM e a homologação em dispositivo dependem de um
  ambiente autenticado com os secrets já configurados no Supabase/Codemagic.
- O app não exibe ainda uma tela dedicada de histórico completo de revisões;
  os registros estão persistidos e disponíveis pelo serviço/RLS.
- O projeto Web precisa consumir os mesmos nomes de tabela, RPCs e payload JSON;
  nenhum arquivo Web foi alterado nesta entrega.
