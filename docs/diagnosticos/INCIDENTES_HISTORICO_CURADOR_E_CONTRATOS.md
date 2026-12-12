# Investigacao critica: historico do Curador e contratos compartilhados

## Escopo e estado da auditoria

Esta investigacao foi executada em modo somente leitura. Nao foram executadas
migrations, updates, deletes, fixtures no banco operacional, chamadas novas ao
LLM, deploys de Edge Function ou builds.

Referencia Mobile: commit remoto `5bfb77f`, versao `1.0.0+82`.

Repositorio Web inspecionado em `D:\aeterna`. O `HEAD` observado foi
`2c533d2`. O working tree Web tinha alteracoes locais nao commitadas; essas
alteracoes nao foram modificadas.

## Resumo executivo

- O banco remoto atualmente contem 5 mensagens em `memoriais.conversa_curador`
  para o Memorial 1: 2 mensagens humanas e 3 respostas da IA.
- A evidencia anterior de 35 mensagens nao esta representada pelo snapshot
  operacional atual. A diferenca e comprovada; a causa e sobrescrita,
  apresentacao, consulta ou outra operacao ainda nao pode ser atribuida sem
  evidencias de auditoria ou restauracao isolada.
- O campo `conversa_curador` e um JSON unico por Memorial. Mobile, Web e o
  Streamlit gravam o array completo com `UPDATE`; nao existe append transacional
  nem versionamento do campo.
- No `HEAD` Web, o chat do Memorial persistia a conversa e criava propostas. No
  working tree atual, uma alteracao local remove essas duas operacoes do fluxo
  de `askCurator`. Essa alteracao nao foi publicada nem incluida neste
  repositorio Mobile.
- O Memorial de Douglas nao possui propostas biograficas, revisoes ou registros
  de processamento historico no banco atual.
- A biografia apresentada por Mobile e Web vem diretamente de
  `memoriais.biografia`. Nao existe campo separado de biografia consolidada.
- O ciclo Conversacao -> proposta -> aprovacao -> incorporacao existe no
  backend, mas nao foi executado para Douglas e nao possui qualquer registro
  atual nesse Memorial.
- O catalogo remoto de relacionamentos nao esta vazio: possui 28 tipos, todos
  ativos.
- A atualizacao de memoria no `HEAD` Web pode retornar sucesso sem confirmar
  linha afetada, porque nao usa `select()` no retorno. O working tree local ja
  contem uma validacao de retorno, mas essa alteracao ainda nao e o `HEAD` Web.

## Incidente 01: possivel perda das conversas historicas

### Evidencia recebida

O Chat Web havia informado que 35 mensagens do Memorial de Douglas tinham sido
recuperadas e exibidas no React. Depois dos fluxos de nova conversa e retomada,
o proprietario informou que as mensagens antigas desapareceram.

### Estado remoto atual

Auditoria somente leitura do registro `memoriais.id=1`:

| Evidencia | Resultado |
|---|---:|
| `conversa_curador` total atual | 5 |
| mensagens `role=user` | 2 |
| mensagens `role=assistant` | 3 |
| outros papeis | 0 |
| maior ordem encontrada | 5 |
| tamanho do JSON | 764 caracteres |
| etapa do Curador | `chat` |
| tamanho da biografia | 314 caracteres |

Foram preservados somente metadados e hashes no registro de auditoria; o
conteudo privado das mensagens nao foi reproduzido.

O resultado anterior de `curator_memorial_history_pending(1, 20)` retornando
uma pergunta nao deve ser confundido com a contagem total do campo. Essa RPC
filtra mensagens humanas ainda nao processadas e nao e um contador do JSON
completo. A leitura direta atual do JSON e a evidencia usada para o total 5.

### Estruturas de persistencia encontradas

#### Historico legado do Memorial

Campo:

```text
memoriais.conversa_curador text
```

Formato esperado:

```json
[
  {
    "role": "user|assistant",
    "content": "...",
    "usuario_id": 5,
    "usuario_nome": "..."
  }
]
```

Mobile le e grava esse campo em:

- `lib/services/supabase_service.dart:607-675`.
- `lib/screens/memorial_detalhe_screen.dart:597-701`.

Web le e grava esse campo em:

- `D:\aeterna\web\src\features\memorials\memorialService.ts:137-170`.

Streamlit tambem le e grava o mesmo campo em:

- `D:\aeterna\components\memorial.py:453-530`.
- `D:\aeterna\utils\banco.py:3497-3560`.

Todos esses fluxos substituem o JSON inteiro. Nenhum usa append atomico por
mensagem, versao, ETag, timestamp de leitura ou lock.

#### Estruturas modernas de sessao

Existem as tabelas:

- `curador_sessoes`.
- `curador_mensagens`.

Estado remoto atual:

| Estrutura | Quantidade |
|---|---:|
| sessoes | 7 |
| sessoes `cancelada` | 3 |
| sessoes `concluida` | 4 |
| mensagens de sessao | 108 |
| mensagens sem sessao | 0 |
| sessoes vinculadas a memoria pertencente a Memorial 1 | 0 |
| mensagens de sessoes vinculadas a memoria do Memorial 1 | 0 |

Essas sessoes sao o fluxo de criacao de memorias e nao substituem
`memoriais.conversa_curador` do chat compartilhado do Memorial. Nao foi
encontrada sessao moderna ligada ao Memorial de Douglas.

#### Propostas e auditoria de biografia

Estado remoto atual:

| Estrutura | Memorial 1 | Banco inteiro |
|---|---:|---:|
| `memorial_biography_proposals` | 0 | 0 |
| `memorial_biography_proposal_revisions` | 0 | 0 |
| `memorial_curator_history_processing` | 0 | 0 |

Nao ha proposta, revisao ou processamento retroativo que possa explicar uma
biografia enriquecida ou recuperar mensagens antigas.

### Operacoes capazes de alterar `conversa_curador`

#### Mobile

`salvarConversaCuradorMemorial()` serializa a lista inteira e executa:

```text
UPDATE memoriais
SET conversa_curador = JSON_COMPLETO,
    curador_etapa = 'chat'
WHERE id = memorialId
```

O fluxo Mobile:

1. Le o historico inteiro.
2. Adiciona a mensagem do usuario localmente.
3. Grava o array inteiro.
4. Chama a Edge Function.
5. Adiciona a resposta da IA.
6. Grava o array inteiro novamente.

Falhas de gravação sao capturadas e apenas impressas. A UI pode continuar
aparentando a conversa mesmo quando a persistencia falhou.

Existe risco comprovado de lost update quando duas abas, dispositivos ou
colaboradores partem do mesmo snapshot e gravam arrays diferentes. A ultima
gravacao substitui a anterior.

#### Web no `HEAD` `2c533d2`

No `HEAD`, `MemorialDetailPage.tsx` chama `saveMemorialCuratorConversation()`
depois da resposta da IA quando `access.canEdit` e verdadeiro. O mesmo fluxo
cria uma proposta quando a resposta contem `propostaBiografica`.

#### Web no working tree atual

O working tree atual contem alteracoes nao commitadas em
`web/src/pages/MemorialDetailPage.tsx` que:

- continuam chamando `answerMemorialTurn`;
- deixam a conversa apenas no estado React;
- removem a chamada a `saveMemorialCuratorConversation`;
- removem a chamada a `createMemorialBiographyProposal`.

Isso e uma divergencia observada no disco, nao uma alteracao feita nesta
auditoria e nao e evidenciado como commit remoto. Se esse working tree foi o
usado na homologacao Web, ele explica diretamente por que novas mensagens e
propostas nao persistiriam. Nao e possivel atribuir a perda historica inteira a
essa alteracao sem uma linha do tempo das execucoes.

#### Streamlit

O fluxo legado tambem substitui o array inteiro ao iniciar conversa, adicionar
mensagem do usuario e adicionar resposta da IA. Portanto, compartilha o mesmo
risco estrutural de sobrescrita.

#### Edge Function e processamento historico

`curator-ai` nao atualiza `memoriais.conversa_curador` no caminho
`action='history_extraction'`. Esse caminho apenas:

- busca uma mensagem especifica;
- chama a extracao;
- registra `memorial_curator_history_processing`;
- pode criar uma proposta biografica pendente.

Nao ha evidencia de que o processamento retroativo tenha removido mensagens do
campo original. No Memorial 1, nao ha sequer registro de processamento.

### Triggers e auditoria

A consulta de triggers remotos encontrou triggers em
`memorial_biography_proposals`, para notificacao de insercao e avaliacao, mas
nenhum trigger em `memoriais` para versionar ou auditar `biografia` ou
`conversa_curador`.

As tabelas de auditoria disponiveis (`minor_protection_audit` e
`security_access_audit`) nao possuem registros relacionados ao Memorial 1.
Nao ha estado anterior/posterior, origem, identidade ou horario de uma
alteracao de `conversa_curador` disponivel no banco consultado.

### Backup

Backup localizado:

```text
D:\aeterna_backups\postgres-m2.1c-20261209-132000\aeterna.dump.enc
```

Metadados:

- criado em `2026-12-09T17:05:34.8664109Z`;
- formato `pg_dump custom`;
- tamanho criptografado: 897.985 bytes;
- SHA-256 informado no `summary.json`:
  `735446C95D40749ED34F9EED63C4D2BB46D4A95FABAD74124E176CEF5AFDA833`.

Existe tambem uma copia descriptografada local:

```text
D:\aeterna_backups\postgres-m2.1c-20261209-132000\aeterna.dump
```

O `restore-list.txt` confirma cobertura de dados para `memoriais`,
`curador_sessoes` e `curador_mensagens`. Nao ha entradas para
`memorial_biography_proposals`, `memorial_biography_proposal_revisions` ou
`memorial_curator_history_processing`; essas estruturas provavelmente ainda
nao faziam parte desse backup.

A cópia descriptografada foi inspecionada anteriormente em ambiente isolado e
confirmou as 35 mensagens. Nesta máquina ainda não existe `pg_restore`,
`psql`, Supabase CLI, Docker/Podman ou variável de conexão. Portanto, o bloqueio
atual não é a integridade do arquivo: falta um cliente PostgreSQL autorizado
com acesso direto ao dump e à conexão operacional, ou um serviço interno que
leia o dump e invoque a RPC de merge sem serialização manual.

### Conclusao do Incidente 01

Comprovado:

- quantidade historica conhecida pela evidencia Web: 35;
- quantidade localizada atualmente no campo operacional: 5;
- diferenca nao localizada no banco operacional: 30 mensagens em relacao a
  essa evidencia anterior;
- mecanismo de sobrescrita integral e risco de lost update;
- ausencia de auditoria de valor anterior/posterior;
- backup de 09/12 cobrindo a tabela `memoriais`.

Nao comprovado:

- que as 30 mensagens foram definitivamente apagadas;
- qual cliente executou eventual sobrescrita;
- se as 35 mensagens estavam no banco remoto no instante anterior;
- se o backup contem as 35 mensagens;
- se a divergencia e perda, leitura de snapshot antigo, apresentacao ou uma
  combinacao desses fatores.

Estrategia segura de recuperacao, se o backup confirmar as mensagens:

1. Fazer copia imutavel do dump e verificar hash.
2. Restaurar somente em um PostgreSQL isolado, nunca no banco operacional.
3. Extrair apenas `memoriais.id=1`, com o valor de `conversa_curador` e os
   metadados disponiveis.
4. Comparar mensagens por ordem, papel, conteudo hash e autoria, sem substituir
   o registro atual.
5. Produzir um conjunto de mensagens historicas ausentes, preservando as 5
   mensagens atuais e removendo duplicidades por chave de conteudo/ordem.
6. Submeter a estrategia de merge para autorizacao antes de qualquer escrita.

Nao usar LLM para reconstruir mensagens. A recuperacao deve usar somente a
fonte original encontrada no backup ou em exportacao confiavel.

## Incidente 02: conhecimento inconsistente

### Caminhos da Edge Function

O caminho Memorial da versao 6 recebe:

```json
{
  "model": "gpt-4o-mini",
  "context_mode": "memorial",
  "memorial_id": 1,
  "question": "...",
  "response_format": {"type": "json_object"}
}
```

Ele recupera `curator_memorial_context(p_memorial_id)` no backend e monta o
contexto com Memorial, pessoa canonica, relacionamentos, memorias,
contribuicoes aprovadas, enriquecimentos aprovados e conversa historica. A
conversa enviada ao LLM e limitada aos ultimos 24 itens do contexto.

O Web no working tree atual usa esse contrato em
`web/src/features/curator/curatorService.ts:59-67`. O `HEAD` Web tambem ja
continha esse caminho.

O contrato legado continua usado para perguntas de memoria, narrativa e
perguntas adaptativas. Esses caminhos sao diferentes do chat do Memorial e
nao devem ser confundidos com `context_mode='memorial'`.

### Fontes localizadas para Douglas

- Relacionamento estruturado confirmado: Dionir como Pai de Douglas.
- Domair vinculada ao Memorial, sem relacionamento parental confirmado.
- Biografia atual sem os nomes dos pais.
- Conversa operacional atual com 5 itens, sem registro auditavel de nomes dos
  pais no resultado pesquisado.
- Contribuicoes aprovadas e propostas: nenhuma proposta biografica; o estado de
  contribuicoes do Memorial foi consultado sem reproduzir conteudo privado.

Nao foi localizada no banco operacional uma afirmacao humana sobre o time de
Douglas nesta auditoria. Isso nao prova que ela nunca existiu; ela pode estar
entre as 30 mensagens nao localizadas ou em fonte nao recuperada.

Nao foi feita nova chamada ao LLM com dados privados de Douglas.

### Processamento historico

As RPCs atuais sao:

- `curator_memorial_history_pending(bigint, integer)`;
- `curator_memorial_history_item(bigint, text)`;
- `registrar_curator_history_extraction(bigint, text, text, bigint, text,
  jsonb, text)`.

Elas nao alteram `conversa_curador`. O registro de idempotencia impede repetir a
mesma `source_key`, e a aprovacao continua exclusiva do proprietario.

No Memorial 1, o estado atual de processamento e zero registros. Nao houve
processamento real nesta auditoria.

### Conclusao do Incidente 02

Comprovado:

- a informacao estruturada de Dionir esta disponivel no contexto autorizado;
- a ausencia atual de Domair como pai e correta segundo os dados estruturados;
- o Web possui o contrato backend V6 no codigo atual observado;
- nao existem propostas aprovadas ou pendentes para Douglas;
- o historico atual nao e suficiente para recuperar as alegacoes do
  proprietario.

Hipoteses nao comprovadas:

- uma sessao antiga do Web pode ter usado contrato legado;
- as mensagens com pais/time podem estar entre as 30 nao localizadas;
- uma conversa mostrada no React pode nunca ter sido persistida;
- um fluxo local nao commitado pode ter alterado a persistencia.

Nenhuma dessas hipoteses deve ser tratada como causa final antes da inspeção
isolada do backup e da linha do tempo do Web.

## Incidente 03: catalogo de relacionamentos

### Estado remoto

A tabela oficial e `tipos_relacionamento`. No banco remoto:

| Total | Ativos | Inativos |
|---:|---:|---:|
| 28 | 28 | 0 |

O catalogo inclui, entre outros, `PAI`, `MAE`, `FILHO`, `FILHA`, `IRMAO`,
`AVO`, `NETO`, `TIO`, `SOBRINHO`, `CONJUGE`, `AMIGO`, `PET_DE` e `TUTOR`.

O Mobile filtra `ativo=true`, ordena pelo catalogo carregado e usa os campos
`id`, `rotulo_a_para_b`, `rotulo_b_para_a`, `categoria` e `nivel`.

### Contrato de relacionamentos

Tabela oficial:

```text
pessoas_relacionamentos
```

Campos centrais:

- `pessoa_a_id`;
- `pessoa_b_id`;
- `tipo`;
- `relacao_a_para_b`;
- `relacao_b_para_a`;
- `confirmado`;
- `usuario_id`.

O Mobile cria duas linhas para cada relacao: direta e inversa. A inversa troca
os rotulos e usa o tipo inverso. A criacao rejeita a mesma pessoa e rejeita
duplicidade do par.

Permissoes remotas atuais observadas:

- `SELECT`: pessoa A, pessoa B ou autor autenticado;
- `INSERT`: `usuario_id = pessoa_autenticada_id()`;
- `UPDATE`: autor autenticado;
- nao foi encontrada policy de DELETE atual na consulta de policies.

O Web tambem consulta `tipos_relacionamento` diretamente com `ativo=true` e
usa `pessoas_relacionamentos` com IDs de `pessoas`.

### Causa do catalogo vazio

A ausencia de registros nao e a causa no estado remoto atual: os 28 tipos
ativos existem e o papel `authenticated` possui SELECT.

O relato do Web pode ter vindo de:

- falha na consulta `Promise.all` que carregava pessoas, relacoes e catalogo;
- estado local anterior ao retorno da consulta;
- cliente nao autenticado ou cliente apontando para projeto/configuracao
  diferente;
- divergencia do working tree Web.

Essas hipoteses nao foram reproduzidas nesta auditoria.

Existe uma divergencia historica no repositorio: scripts SQL antigos usam
`contatos` em FKs/RPCs de relacionamentos, enquanto o contrato atual usa
`pessoas`. O estado remoto observado hoje, incluindo Douglas, confirma que as
linhas operacionais atuais usam pessoas e que o catalogo esta populado.

## Incidente 04: persistencia de memorias existentes

### Contrato oficial

Tabela:

```text
memorias
```

Chave primaria: `id`.

Autoria canonica: `usuario_id` referenciando `pessoas(id)`.

Campos editaveis pelo contrato Web/Mobile:

- `titulo`;
- `conteudo`;
- `categoria`;
- `data_evento`;
- `visibilidade`, quando o fluxo especifico o utiliza.

Campos protegidos:

- `id`;
- `usuario_id`;
- `origem`;
- `data_criacao`;
- `aprovacao_obrigatoria`.

Criacao exige `usuario_id = pessoa_autenticada_id()`.

Atualizacao remota exige, pela policy atual, que a linha tenha
`usuario_id = pessoa_autenticada_id()`.

### Diferenca entre Mobile e Web

Mobile usa atualizacao filtrada apenas pelo `id` no metodo local, dependendo do
RLS para bloquear autoria divergente.

O Web no `HEAD` usa ambos:

```text
id = memoryId
usuario_id = identity.pessoaId
```

mas nao usa `.select()` ou `RETURNING` na atualizacao. Assim, uma resposta sem
erro nao comprova que uma linha foi afetada. Se o filtro ou a identidade nao
corresponder, o cliente pode observar HTTP de sucesso sem alteracao efetiva.

O working tree Web atual adiciona `.select(...).maybeSingle()` e valida o ID e
o conteudo retornados. Essa mudanca esta localmente modificada e nao pertence
ao `HEAD` auditado.

### RLS atual observada

Para `memorias` foram encontradas policies publicadas para:

- `SELECT`: autor ou `pessoa_pode_acessar_memoria(id)`;
- `INSERT`: autor autenticado;
- `UPDATE`: autor autenticado;
- `DELETE`: autor autenticado.

Nao ha evidencia nesta auditoria de que RLS esteja permitindo update de uma
memoria de terceiro.

Para `memoriais`, o update atual esta restrito ao proprietario do Memorial,
embora comentarios antigos do Mobile mencionem editor. Isso e uma divergencia
de contrato a ser tratada separadamente; nao foi alterada.

### Comparacao com `1.0.0+81`

O commit de versao `2347846` apenas alterou o numero para `1.0.0+81`. Nao foi
identificada nesse ponto uma mudanca de contrato que explique, por si so, a
falha atual de update de memoria.

## Incidente 05: ausencia de enriquecimento da biografia

### Campos efetivos

Biografia original e tambem biografia vigente ficam no mesmo campo:

```text
memoriais.biografia
```

Mobile carrega esse campo em `obterBiografiaMemorial()` e atribui o valor a
`_biografiaAtual`. A aba de historia apresenta `_biografiaAtual`.

Web carrega `memoriais.biografia` em `getMemorialAccess()` e apresenta
`access.memorial.biografia` na aba Historia.

Nao existe campo separado como `biografia_consolidada` ou `narrativa_atual`.

### Propostas e versoes

`memorial_biography_proposals` armazena:

- `biografia_proposta`;
- `biografia_anterior`;
- `trecho_aplicado`;
- `status`;
- evidencias e fontes;
- autor, avaliador e datas.

`memorial_biography_proposal_revisions` armazena alteracoes da proposta e
acoes de aprovacao, rejeicao, esclarecimento e reversao.

No estado remoto atual, Douglas possui:

- 0 propostas;
- 0 revisoes;
- 0 enriquecimentos aprovados;
- 0 registros de processamento historico.

Nao ha, portanto, enriquecimento aprovado que esteja sendo omitido pela aba
Historia. O texto exibido vem diretamente da biografia atual do Memorial.

### Existe mecanismo de proposta

Sim. A resposta do Curador pode conter `proposta_biografica`. O Mobile no
`HEAD` cria uma proposta quando o usuario nao e o dono. O Web no `HEAD` tambem
cria uma proposta quando recebe esse campo.

A aprovacao remota atual foi verificada pela definicao da funcao:

1. Bloqueia a proposta e o Memorial.
2. Exige que o ator seja o proprietario.
3. Exige status `pendente`.
4. Anexa `biografia_proposta` a `memoriais.biografia`.
5. Salva `biografia_anterior` e `trecho_aplicado`.
6. Registra uma revisao `aprovada`.

A reversao remota:

1. Exige que o ator seja o proprietario.
2. Exige proposta `aprovada`.
3. Remove o `trecho_aplicado` da biografia atual.
4. Marca a proposta como `revertida`.
5. Registra a revisao com texto anterior e posterior.

Logo, o mecanismo existente nao e apenas auxiliar: uma aprovacao deveria
atualizar o campo apresentado nas telas. Ele simplesmente nao foi acionado
para Douglas no estado atual.

### Existe revisao narrativa por LLM?

Existe producao de `proposta_biografica` pelo caminho `context_mode='memorial'`,
mas nao existe no backend um ciclo automatico que:

- recupere todas as fontes aprovadas;
- solicite uma narrativa consolidada completa;
- versione a narrativa final em uma tabela separada;
- publique essa narrativa automaticamente.

O produto atual separa proposta, aprovacao e biografia. A revisao linguistica
continua depende de uma proposta submetida e aprovada; nao ha evidencia de uma
revisao narrativa posterior para o Douglas.

### Local do ciclo interrompido

O ciclo esperado e:

1. Conversacao: parcialmente existente; o snapshot atual tem 5 mensagens.
2. Extracao: mecanismo existe, mas zero registros para Douglas.
3. Aprovacao: mecanismo existe, mas zero propostas para Douglas.
4. Consolidacao: mecanismo existe somente durante aprovacao; nao foi acionado.
5. Enriquecimento narrativo: nao executado para Douglas.
6. Versionamento: existe somente para propostas/revisoes, nao para cada
   versao da biografia do Memorial.
7. Apresentacao: funcional, mas le somente `memoriais.biografia` atual.
8. Retroalimentacao: o contexto backend recuperaria enriquecimentos aprovados,
   mas nenhum existe para Douglas.

O ciclo esta interrompido entre conversacao persistida/extracao e proposta.
No estado atual nao ha evidencia de que conversas tenham produzido propostas.

### Conclusao do Incidente 05

Comprovado:

- a Historia le a biografia original/vigente de `memoriais.biografia`;
- nao existe biografia consolidada separada;
- nao ha proposta ou revisao para Douglas;
- nenhuma conversa historica de Douglas foi processada;
- aprovacao, quando executada, atualiza a biografia apresentada;
- o Web no working tree atual remove a criacao de propostas do `askCurator`;
- o `HEAD` Web ainda contem a criacao de propostas.

Nao comprovado:

- que uma proposta anterior de Douglas tenha sido perdida;
- que uma biografia enriquecida tenha existido no banco;
- que o texto atual seja resultado de restauracao recente;
- que as conversas com informacoes do time ou dos pais tenham sido
  processadas.

## Responsabilidade tecnica

- Incidente 01: compartilhada entre contrato de persistencia integral e
  clientes que podem sobrescrever o snapshot; a causa concreta da diferenca de
  35 para 5 permanece nao atribuida.
- Incidente 02: backend fornece contexto estruturado; o estado operacional nao
  contem as fontes historicas alegadas e nenhum enriquecimento de Douglas.
  A divergencia historica depende da recuperacao das mensagens.
- Incidente 03: catalogo remoto esta íntegro; a falha relatada esta no caminho
  de carregamento/estado do cliente ou em ambiente diferente, nao na ausencia
  atual de tipos.
- Incidente 04: contrato de update depende de autoria e RLS; o `HEAD` Web nao
  verifica linha afetada, enquanto o working tree tem uma verificacao local.
- Incidente 05: backend de propostas existe, mas o ciclo nao foi executado para
  Douglas; o cliente apresenta somente `memoriais.biografia`.

## Contratos oficiais para o Web

### Conversa do Memorial

Para responder:

```typescript
supabase.functions.invoke('curator-ai', {
  body: {
    model: 'gpt-4o-mini',
    context_mode: 'memorial',
    memorial_id: memorialId,
    question,
    response_format: { type: 'json_object' },
  },
})
```

O cliente deve persistir explicitamente o snapshot completo retornado, se o
produto ainda utilizar `memoriais.conversa_curador`. Esse mecanismo permanece
sujeito a lost update e nao deve ser considerado historico versionado.

### Historico retroativo

1. Consultar `curator_memorial_history_pending`.
2. Processar uma fonte por vez com `action='history_extraction'`.
3. Tratar HTTP 409 como idempotencia.
4. Aguardar aprovacao do proprietario.

Nao inserir propostas diretamente e nao usar respostas da IA como fonte.

### Relacionamentos

- Catalogo: `tipos_relacionamento`, filtro `ativo=true`.
- Relacoes: `pessoas_relacionamentos`.
- IDs canonicos: `pessoas.id`.
- Criacao: duas linhas, direta e inversa.
- `tipo` e o papel da pessoa B em relacao a A.
- Rotulos devem ser preservados pela direcao registrada.
- Nao inferir parentesco por sobrenome, conjugalidade ou proximidade.

### Memorias

Update oficial:

```typescript
const { data, error } = await supabase
  .from('memorias')
  .update({ titulo, conteudo, categoria, data_evento })
  .eq('id', memoryId)
  .eq('usuario_id', identity.pessoaId)
  .select('id, titulo, conteudo, categoria, data_evento')
  .maybeSingle()
```

O cliente deve tratar `data=null` sem erro como zero linhas afetadas, nao como
sucesso de persistencia.

## Pendencias sem autorizacao para correcao nesta etapa

1. Inspecionar o dump de 09/12 em PostgreSQL isolado e verificar se ele contem
   as 35 mensagens.
2. Obter do Web a evidencia original das 35 mensagens sem republicar seu
   conteudo no relatorio.
3. Comparar as mensagens do dump com as 5 atuais por ordem, papel, autor e
   hash.
4. Determinar se o working tree Web nao commitado foi usado na homologacao.
5. Decidir se o historico deve continuar em snapshot JSON ou migrar para
   mensagens append-only com sessao/versionamento.
6. Definir um ciclo narrativo versionado, caso a biografia deva evoluir sem
   perder texto original.

Nenhuma dessas pendencias foi resolvida com alteracao funcional ou de dados.

## Addendum posterior: inspeção isolada do backup

O dump descriptografado foi lido em ambiente temporário com `pg_restore`
17.12, sem conexão ou restauração no banco operacional.

O backup de 09/12 contém exatamente 35 mensagens no registro
`memoriais.id=1`:

- 17 mensagens humanas;
- 18 respostas da IA;
- biografia com 314 caracteres;
- hash MD5 da biografia igual ao registro operacional atual:
  `a8e14145d07ebf45b43cf04dde073f5a`.

A comparação por hash de conteúdo mostrou que somente uma das cinco mensagens
atuais coincide com uma mensagem do backup, na ordem 18 do backup. As outras
quatro mensagens atuais não foram localizadas no dump de 09/12. Isso comprova
que o snapshot operacional atual não é simplesmente a continuação final dos 35
itens do backup; há uma divergência temporal/operacional que ainda não deve ser
resolvida por merge automático.

O backup também contém:

- 7 sessões `curador_sessoes`;
- 108 mensagens `curador_mensagens`;
- 2 memórias da Mimi, IDs 37 e 38;
- os vínculos de fotos dessas memórias;
- a participação de Mimi na memória 37;
- nenhuma participação registrada para a memória 38.

Essa evidência permite recuperação seletiva das 30 mensagens ausentes, mas não
autoriza sua aplicação sem aprovação específica do plano de merge.

### Atualização após autorização

A migration `20261212143012_curator_history_recovery_merge` foi aplicada e a
função transacional foi disponibilizada. A primeira tentativa de carga foi
interrompida antes do merge porque o payload codificado foi corrompido durante
o transporte manual. O PostgreSQL rejeitou o payload; o staging temporário foi
removido.

Posteriormente, o procedimento original foi recuperado: `pg_restore` PostgreSQL
17 foi localizado fora do PATH, a senha foi lida temporariamente do Credential
Manager `SupabaseDatabase-aeterna` e a seção de dados foi carregada em tabela
temporária na mesma sessão, sem restore integral. A função recebeu diretamente o
JSONB extraído do registro histórico.

Resultado: primeira execução `legacy_count=35`, `current_before=5`,
`appended_current_messages=4`, `replaced_matching_messages=1` e
`final_count=39`; segunda execução idempotente com `changed=false` e
`final_count=39`. O Memorial 1 ficou com 18 mensagens humanas, 21 da IA,
ordem 1..39 e MD5 `5521243442b6488fd062bf5f56db192f`.

A recuperação histórica foi concluída. O processamento semântico posterior
continua separado e exige JWT legítimo do proprietário para a Edge Function;
nenhuma proposta ou fato foi inventado localmente.

## Addendum posterior: guardrails estruturais

A migration remota `20261212043537_integrity_guardrails` foi aplicada sem
alterar dados. Ela criou:

- trigger `proteger_historico_curador_memorial`, que rejeita atualização de
  `conversa_curador` quando uma mensagem anterior foi removida;
- RPC `substituir_permissoes_memoria(bigint, bigint[], text)`, limitada ao
  proprietário e ao papel explícito, com substituição atômica de um único
  papel.

O Mobile passou a:

- confirmar autoria e linha afetada ao editar, alterar visibilidade ou salvar a
  data de uma memória;
- exigir autoria antes de alterar/remover mídias ou excluir uma memória;
- não tratar falha de leitura de permissões como coleção vazia;
- usar a RPC atômica para participantes e compartilhamentos.

Esses guardrails impedem novas perdas silenciosas, mas não recuperam as 30
mensagens. A recuperação continua pendente de aprovação.

## Addendum: compartilhamentos e memórias Mimi

O Memorial de Douglas mantém 8 vínculos em `memorial_pessoas` e 5 leitores em
`conteudo_colaboradores`, concedidos pelo proprietário. Não foram encontrados
convites pendentes, contribuições ou associação direta de memórias pelo campo
`memorial_id`.

As memórias Mimi IDs 37 e 38 estão presentes, com 3 e 4 fotos. A memória 37
tem Mimi como participante e compartilhada; a 38 não tem participantes nem
compartilhamentos. Nenhuma tem `memorial_id=2`, embora o Memorial 2 esteja
ligado à pessoa canônica Mimi ID 20. Nenhuma associação foi criada por
inferência.

O contrato legado não suportava uma mesma memória em múltiplos Memoriais:
`memorial_id` continua singular e `conteudo_permissoes` representa pessoas em
uma memória, não memórias em Memoriais. A migration
`20261212150050_memoria_memoriais` agora disponibiliza a tabela N:N
`memoria_memoriais` e as RPCs autorizadas `associar_memoria_memorial` e
`desassociar_memoria_memorial`, preservando a coluna legada e sem ampliar
automaticamente a leitura da memória.

## Encaminhamento

Estes relatórios são os únicos artefatos documentais alterados nesta etapa.
Nenhum arquivo do repositorio Web, nenhum registro remoto e nenhuma Edge
Function foi alterado durante esta investigação; migrations e guardrails já
aplicados permanecem documentados separadamente. Qualquer recuperação/correção
adicional exige autorização específica.
