# R21 - Alinhamento funcional e qualidade do Curador

Data: 2026-12-13

## Escopo e limites

Esta etapa alterou somente o Mobile e os contratos compartilhados do Supabase.
O repositorio Web nao foi modificado. Douglas e Mimi nao foram usados como
fixtures de escrita e nenhum backfill real foi executado. A versao Mobile
continua `1.0.0+82`; nenhum build foi gerado.

## Divergencias corrigidas

### Participantes

O seletor antigo consultava somente `pessoas_relacionamentos`, excluindo
contatos pendentes, pessoas sem conta, falecidos sem Memorial e pets sem uma
relacao formal visivel. Tambem retornava uma lista vazia apos erro de consulta,
permitindo que uma confirmacao removesse selecoes existentes.

Correcoes:

- `PessoaRepository.listarPessoasParaMemoria()` consulta identidades canonicas
  autorizadas pela policy de `pessoas`.
- `PessoaPickerSheet` agora possui pesquisa por nome/email, selecao multipla,
  avatar, fita de luto e texto `In memoriam`.
- A pesquisa nao altera a selecao; confirmar retorna todos os ids selecionados.
- Falha de consulta exibe erro e retry, sem habilitar confirmacao destrutiva.
- Atualizacao de pessoas na tela de memoria preserva a lista anterior quando a
  recarga falha.
- A origem `memorial_pessoas` continua separada de permissao de leitura.

Classificacao: corrigido e validado.

### Associacao automatica a Memoriais

Migration: `r21_memory_memorial_participation`.

```sql
substituir_permissoes_memoria(
  p_memoria_id bigint,
  p_pessoa_ids bigint[] default '{}'::bigint[],
  p_papel text default 'participante'
) returns jsonb
```

Para `p_papel='participante'`, a RPC, em uma unica transacao:

1. substitui somente o papel solicitado em `conteudo_permissoes`;
2. associa a memoria aos Memoriais dos participantes falecidos que possuem
   `memorial_pessoas`;
3. remove somente linhas `origem='automatica_participacao'` que deixaram de ter
   participante correspondente;
4. preserva linhas `origem='explicita'`;
5. nao cria Memorial para falecido sem Memorial.

`memoria_memoriais.origem` possui os valores `explicita` e
`automatica_participacao`.

```sql
associar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
) returns void

desassociar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
) returns void
```

Associacao explicita promove uma associacao automatica para `explicita`.
Desassociacao manual remove somente associacoes explicitas. A autorizacao
continua exigindo que o usuario gerencie a memoria ou o Memorial.

Classificacao: corrigido e validado com fixture autenticada.

### Criacao dentro do Memorial

O Memorial agora oferece `Criar lembranca`. O fluxo abre o mesmo editor
pesquisavel, preseleciona as pessoas vinculadas ao Memorial e, apos criar a
memoria, chama `associar_memoria_memorial`. O seletor de Memorial nao foi
duplicado no editor generico.

`Associar memórias existentes` e o gerenciamento de associacoes existentes
foram preservados.

Classificacao: corrigido em codigo; homologacao visual em dispositivo ainda
pendente.

### Falecidos e pets

- Pessoas falecidas deixaram de ser ocultadas da lista de Pessoas.
- PessoaAvatar continua usando fita preta e agora o seletor tambem mostra
  `In memoriam`.
- Pessoa falecida abre seu Memorial; sem Memorial, o usuario autorizado recebe
  a opcao de criacao.
- Pet falecido nao abre `PessoaDetalheScreen`; abre Memorial existente ou
  oferece criacao. Erro de consulta nao e tratado como ausencia.
- Pets vivos continuam em fluxo especifico, sem conta ou administracao de
  permissoes.
- Especie, raca e avatar seguro do R20 permanecem separados.

Classificacao: corrigido em codigo; homologacao visual em dispositivo pendente.

## Curador de memórias

### Contexto e separacao semantica

`curator-ai` foi atualizado e implantado como runtime version `10`,
`ACTIVE`, `verify_jwt=true`.

O prompt V9 agora determina explicitamente que:

- participantes estruturados sao fonte oficial e nao devem ser perguntados
  novamente;
- criticas ao Curador, reclamacoes, instrucoes editoriais e comentarios da
  interface nao sao fatos nem propostas biograficas;
- conflitos entre pessoa canonica e participante devem ser esclarecidos, nao
  inventados.

No Mobile, o prompt de narrativa tambem exclui metacomentarios da ferramenta.
As mensagens continuam persistidas no historico, mas o fallback narrativo e as
analises nao incorporam esses comentarios.

### Evidencia real

Runner: `scripts/r20_proposal_fixture.ps1`

Execucao final: `bf818348038d44c0a8ee440037113174`.

- participante previamente vinculado: o Curador usou o nome e nao repetiu
  pergunta de quem estava presente;
- critica explicita a perguntas/interface: `proposal_id` permaneceu nulo;
- fato novo: proposta semantica criada como `pendente`;
- idempotencia: uma proposta para a mesma chave;
- terceiro: bloqueado ao aprovar;
- proprietario: aprovou o fato;
- aprovacao nao publicou a narrativa;
- publicacao posterior alterou a biografia e criou uma versao;
- conhecimento aprovado apareceu em nova sessao;
- concorrencia: uma operacao, uma mensagem humana e uma resposta da IA.

Uma resposta de conflito entre o participante e a pessoa canonica foi mantida
como esclarecimento, sem inventar identidade nem perguntar novamente a lista de
participantes.

Classificacao: corrigido e validado com LLM real.

## Ciclo biografico

Migration: `r21_biography_publication`.

### Aprovacao factual

```sql
aprovar_proposta_biografia(
  p_proposta_id bigint
) returns memorial_biography_proposals
```

Exige o proprietario do Memorial. Marca o fato como `aprovada`, preserva
`biografia_anterior` e conhecimento aprovado, mas nao altera
`memoriais.biografia`.

### Publicacao narrativa

```sql
publicar_proposta_biografia(
  p_proposta_id bigint
) returns memorial_biography_proposals
```

Exige o proprietario e uma proposta `aprovada`. Combina a narrativa vigente com
o texto aprovado, grava `memorial_biography_versions`, marca `publicada_em` e
`publicada_por`, e registra uma revisao distinta.

O Mobile passou a exibir `Aprovar fato` e, somente depois, `Publicar na
biografia`. A biografia exibida consulta `memoriais.biografia`, portanto mostra
a versao efetivamente publicada.

### Compatibilidade

- conhecimento aprovado continua sendo fonte de contexto do Curador;
- historico de sessoes R20 permanece separado;
- propostas de terceiros continuam dependendo de aprovacao exclusiva do dono;
- rollback preserva os contratos anteriores de aprovacao direta, caso seja
  necessario reverter a migration.

Classificacao: corrigido e validado em fixture isolada. Nenhum Memorial real
foi alterado.

## Fixture de participantes

Runner: `scripts/r21_memory_participant_fixture.ps1`.

Execucao: `3526cf0d0a54498b8cddab81ebaa3899`.

Resultados:

- pessoa viva, pessoa falecida, pet vivo, pet falecido e falecido sem Memorial
  participaram na mesma memoria;
- dois Memoriais existentes receberam associacoes automaticas;
- a memoria do falecido sem Memorial nao criou Memorial;
- remocao dos falecidos removeu somente a associacao automatica;
- associacao explicita permaneceu;
- terceiro nao conseguiu substituir participantes;
- limpeza exclusiva das pessoas, memoriais, memoria e identidades sinteticas.

## Contratos preservados

- `substituir_permissoes_memoria` continua substituindo apenas o papel pedido.
- `conteudo_permissoes` continua diferente de autoria e associacao a Memorial.
- `memoria_memoriais` nao concede leitura; RLS e `pessoa_pode_acessar_memorial`
  continuam aplicaveis.
- `listarMemoriasCompartilhadasComigo` continua excluindo autoria propria da
  area de recebidas.
- contratos R20 de sessoes, idempotencia, falhas, avatar e Storage nao foram
  removidos.
- catalogo de relacionamentos nao foi recriado nem alterado.

## Desempenho

Nao foi identificado um novo gargalo mensuravel em dispositivo nesta etapa.
O seletor evita N+1 ao buscar pessoas em lote. Nao foram afirmados tempos de
dispositivo fisico.

## Encaminhamento tecnico para o Chat Web

1. Usar `substituir_permissoes_memoria` para participantes e compartilhar o
   resultado; nao duplicar a regra de Memorial no React.
2. Usar `memoria_memoriais.origem` para distinguir participacao automatica de
   associacao explicita.
3. Nao excluir associacao automatica por uma consulta parcial; repetir a RPC
   idempotente com a lista oficial completa.
4. Separar `aprovar_proposta_biografia` de
   `publicar_proposta_biografia`; somente a segunda altera a biografia vigente.
5. Manter criticas da ferramenta no historico, nunca em fatos ou propostas.
6. Tratar participante, autoria, permissao e Memorial como identidades e
   contratos independentes.

## Validacao de codigo

- `flutter analyze --no-pub`: 0 erros; warnings/infos preexistentes permanecem.
- `flutter test --no-pub`: 26 testes aprovados.
- Fixtures autenticadas executadas contra Supabase real e LLM real.
- Nenhum build gerado.

## Pendencias externas

- Homologacao visual em dispositivo ainda precisa confirmar navegacao de pets e
  falecidos, seletor e criacao de lembranca dentro do Memorial.
- A consulta exata do erro do catalogo Web nao foi disponibilizada; nenhum
  backend foi alterado especulativamente por essa pendencia.
- Nao houve medicao de desempenho em dispositivo fisico.
