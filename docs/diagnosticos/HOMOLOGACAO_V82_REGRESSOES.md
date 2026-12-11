# Homologacao V82 — Regressoes funcionais

Data da investigacao: 2026-12-11

## Escopo

Investigacao da versao `1.0.0+82`, comparada com o estado funcional anterior
ao commit `788479c` (`1.0.0+81`). Nao houve rollback indiscriminado, exclusao
de dados, alteracao do Android, pagamentos ou repositorio web.

## 1. Memorial de Douglas

### Evidencias somente leitura

- O memorial original existe: `memoriais.id=1`, nome
  `Douglas Luis Siqueira Carrião`, proprietario `usuario_id=5`.
- O memorial tem oito vinculos em `memorial_pessoas`: pessoas `5, 6, 8, 10,
  11, 12, 14 e 25`.
- A pessoa canônica representada é `pessoas.id=25`, com `falecido=true` e
  nome completo igual ao memorial.
- A conversa compartilhada do Curador permanece em
  `memoriais.conversa_curador`.
- Existe compartilhamento histórico em `conteudo_colaboradores`: memorial 1,
  papel `leitor`, pessoa `8`, concedido por `5`.
- Nao existem atualmente linhas em `contribuicoes` com `memorial_id=1` nem
  memorias com `memorial_id=1`. Esses registros nao foram recriados.

### Causas comprovadas

1. O RPC `memorial_da_pessoa(bigint)` falhava no banco com
   `column reference "pessoa_id" is ambiguous`. O perfil tratava a falha como
   memorial inexistente e mostrava `Criar memorial para esta pessoa`.
2. A policy `mem_select` de `memoriais` permitia somente
   `usuario_id = pessoa_autenticada_id()`. Isso impedia a leitura de memoriais
   legitimamente vinculados ou compartilhados por outras contas.
3. `PessoaDetalheScreen._abrirMemorial` consultava somente
   `listarMemoriais()`, que filtra memoriais próprios. O botão de abertura nao
   funcionava para um memorial colaborativo.

### Correcoes

- Corrigido o RPC mantendo a assinatura pública original e usando `$1`, sem
  `DROP FUNCTION` e sem alterar registros históricos.
- Criada a funcao `pessoa_pode_acessar_memorial(bigint)` como `SECURITY
  DEFINER`, autorizando somente proprietário, pessoa vinculada ou colaborador
  explícito.
- Policies de leitura foram ajustadas para `memoriais`, `memorial_pessoas`,
  `conteudo_colaboradores` e `contribuicoes`, sempre usando a autorização
  acima.
- O perfil agora abre pelo método direto `obterMemorialPorId`, sem limitar ao
  conjunto de memoriais próprios.
- Verificacao remota pós-migration: `memorial_da_pessoa(25)` retorna memorial
  `1`, `Douglas Luis Siqueira Carrião`.

Migration aplicada: `homologacao_v82_memorial_access` (registro remoto
`20261211210024`).
Rollback versionado em:
`supabase/migrations/20261211150000_homologacao_v82_memorial_access_rollback.sql`.
O rollback nao remove dados.

## 2. Pessoas, pets e memoriais

- Pessoas agora exibem somente humanos vivos; registros falecidos continuam no
  banco e no Mapa da Família.
- Pets continuam filtrados por `tipo='pet'`, mas pets falecidos permanecem na
  área Pets com a indicação visual `In memoriam`. O memorial também continua na
  área Memoriais.
- Acesso ao memorial original de pessoa ou pet falecido usa o vínculo
  existente, sem criar memorial duplicado.
- Auditoria da Mimi: `pessoas.id=20` e `memoriais.id=2` existem, ambos com
  `foto_perfil` nulo. A busca somente leitura em `storage.objects` nao encontrou
  objeto identificável por `mimi` ou `memorial`. Portanto o avatar ausente nao
  é uma falha comprovada de URL assinada; falta referência e não foi criado
  objeto substituto.

## 3. Contadores

### Causa

O caminho de contadores de humanos consultava a coluna inexistente
`contribuicoes.usuario_id`, capturava a exceção e apresentava zero para
contribuições. Isso era silencioso.

### Correção

- Contribuições de patrimônio publicado passam a usar
  `contribuicoes.usuario_dono_id`, com `status='aprovado'`.
- Falhas parciais agora ficam marcadas em `PessoaEstatisticas.erroParcial` e
  a tela informa que parte dos dados nao foi carregada, em vez de representar
  falha como zero.
- Memórias, fotos e vídeos continuam contando conteúdo publicado pela pessoa,
  não aparições em memórias de terceiros. RLS do Supabase permanece aplicado.

### Evidencia do proprietário canônico

Para `pessoas.id=5`, a leitura administrativa encontrou 32 memórias, 32 fotos,
5 vídeos e 1 contribuição aprovada como `usuario_dono_id=5`. Para `id=25`
(Douglas), encontrou zero conteúdo publicado, o que é compatível com o modelo:
o memorial e a conversa existem, mas Douglas não publicou memórias como conta.

## 4. Feed de comunidades

### Causa

O RPC compartilhado `get_personalized_community_feed` também retorna linhas
`source='own_or_individual'` com `community_id=null`, pois ele atende ao feed
consolidado. A tela intitulada `Feed das comunidades` consumia essas linhas
sem filtro. O usuário canônico não possui membros ativos nem publicações em
comunidades; por isso via as próprias memórias nessa área.

### Correção

- `CommunityService.feed` agora aceita somente itens com `communityId`.
- `CommunityFeedScreen` não consulta publicações quando não há comunidades
  ativas do usuário.
- Foi adicionado estado vazio distinto para ausência de participação e para
  comunidade sem publicações.
- O RPC compartilhado nao foi alterado, preservando o possível feed
  consolidado para outros consumidores.

## 5. Desempenho e Mapa da Vida

### Gargalo comprovado

`MapaVidaScreen` fazia uma chamada sequencial a
`listarRelacionamentosConfirmados` para cada memória. A conta canônica possui
32 memórias próprias, portanto a abertura podia executar até 32 consultas em
série. Além disso, uma exceção deixava o estado de carregamento sem uma
mensagem de erro.

### Correção

- Criado `listarIdsComRelacionamentosConfirmados`, com duas consultas em
  paralelo: origem e destino, usando `inFilter` e `status='confirmado'`.
- O mapa agora exibe erro e opção de tentar novamente; não transforma falha em
  mapa vazio.
- Não houve alteração de RLS, validade de URL assinada, bucket ou segurança.

### Medições disponíveis

- Antes: até 32 consultas sequenciais para 32 memórias.
- Depois: 2 consultas paralelas por abertura.
- `EXPLAIN ANALYZE` remoto da consulta de origem: execução observada de
  `0.05 ms` no banco, sem linhas de relacionamento confirmadas para a conta
  consultada. Esse número não representa latência do dispositivo.
- Não foi possível medir tempo real de abertura no iPhone a partir do Windows;
  a validação física permanece pendente.

## Arquivos alterados

- `lib/screens/pessoa_detalhe_screen.dart`
- `lib/screens/pessoas_screen.dart`
- `lib/screens/pets_screen.dart`
- `lib/screens/community_feed_screen.dart`
- `lib/screens/mapa_vida_screen.dart`
- `lib/services/community_service.dart`
- `lib/services/memory_relationship_service.dart`
- `lib/services/pessoa_timeline_service.dart`
- `lib/models/pessoa_linha_tempo.dart`
- `supabase/migrations/20261211150000_homologacao_v82_memorial_access.sql`
- `supabase/migrations/20261211150000_homologacao_v82_memorial_access_rollback.sql`
- `docs/diagnosticos/HOMOLOGACAO_V82_REGRESSOES.md`

## Validacao

- `flutter test test/apple_storekit_contract_test.dart
  test/storage_access_service_test.dart`: passou.
- `flutter analyze --no-pub`: 0 erros; avisos/informacoes preexistentes e
  alguns avisos de estilo nos arquivos tocados.
- Nenhum build foi gerado.
- Nenhuma validacao física no TestFlight foi executada após as correções.

## Encaminhamento ao Chat Web

Esta correção alterou o backend compartilhado. O contrato efetivamente
implantado é:

- `memorial_da_pessoa(pessoa_id)` retorna o memorial vinculado via
  `memorial_pessoas` sem ambiguidade de parâmetro.
- `pessoa_pode_acessar_memorial(memorial_id)` autoriza proprietário, pessoa
  vinculada ou colaborador explícito.
- Leitura de `memoriais`, `memorial_pessoas`, `conteudo_colaboradores` e
  contribuições de memorial respeita esse contrato.
- O RPC de feed comunitário permanece capaz de retornar o feed consolidado;
  o mobile filtra a tela exclusiva de comunidades.

Critérios de aceite para o site: abrir o memorial 1 a partir da pessoa 25 sem
criar outro; mostrar conversa e compartilhamentos autorizados; impedir leitura
por conta sem vínculo; manter listas de pessoas, pets e memoriais separadas;
não expor memórias próprias no feed exclusivo de comunidades.

## Pendencias

- Confirmar no dispositivo o memorial do Douglas, o acesso colaborativo e os
  estados vazios do feed.
- Confirmar no dispositivo a abertura do Mapa da Vida e o tempo percebido.
- Definir uma referência autorizada para o avatar da Mimi, caso o proprietário
  queira recuperar uma imagem específica.
- Pagamentos e roadmap continuam suspensos.
- A versão permanece `1.0.0+82`; nenhum build `1.0.0+83` foi gerado.
