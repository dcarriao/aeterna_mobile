# R222 - Desempenho da resolucao de midias

Data: 2026-12-13

## Escopo

Investigacao exclusiva do caminho de midias. Nao foram alterados Mobile, Web,
Curador, RLS, policies, Storage, dados historicos, migrations ou buckets. A
migration R22 suspensa permaneceu local e nao rastreada.

## Fluxo atual

O caminho frio atual de uma referencia Storage e:

1. `StorageAccessService.resolveReference()` normaliza bucket e path no
   processo Dart.
2. `storage.from(bucket).createSignedUrl(path, 3600)` chama o Storage API.
3. O Storage aplica `m21c_storage_authenticated_select`.
4. A policy chama `pessoa_pode_acessar_midia(bucket, path)` quando o objeto nao
   e diretamente do dono.
5. O Storage consulta `storage.objects` e emite a URL assinada.
6. O Mobile chama adicionalmente `record_storage_event('url_issued', ...)`.
7. A URL e guardada em cache estatico por identidade, bucket e path.

O cache evita uma nova assinatura em chamadas sequenciais para a mesma chave.
O `StorageAccessService` tambem deduplica assinaturas e auditorias concorrentes
por identidade, bucket, caminho e geracao do cache. `RemoteFoto` guarda o
Future resolvido no State, em vez de cria-lo durante cada `build`.

## Versao 81

O commit funcional da versao 81 foi `2347846`. Nesse commit:

- nao existia `lib/services/storage_access_service.dart`;
- `RemoteFoto` usava `PessoaRepository.resolverUrlFoto()` e `Image.network`;
- o caminho nao fazia assinatura Storage nem chamada `record_storage_event`.

O fluxo atual de URLs assinadas foi introduzido posteriormente, incluindo os
commits de refatoracao Storage e auditoria de emissao. Isso explica a
diferenca de latencia, mas a versao 81 nao e uma alternativa de seguranca para
ser restaurada sem reavaliar as policies atuais.

## Fixture autenticada

Runner: `scripts/r222_media_resolution_benchmark.ps1`

Execucao final: `7f71849fa27b4fdc8712007dbf9321c7`.

Fixture criada com JWT real:

- uma pessoa autenticada;
- uma memoria sintetica privada;
- uma foto sintetica;
- um objeto real no bucket privado `fotos`;
- dez repeticoes por etapa;
- limpeza completa de pessoa, memoria, foto, objeto, auditoria e Auth.

Verificacao posterior: zero proprietarios sinteticos e zero objetos com prefixo
`r222/` permaneceram.

## Medicoes autenticadas

Os tempos abaixo incluem rede, PostgREST/Storage e processamento do request.
Nao sao somente tempo de PostgreSQL.

| Etapa | Mediana | Maximo | Chamadas |
|---|---:|---:|---:|
| `storage_canonical_reference` | 276,20 ms | 276,20 ms | 1 |
| `storage_reference_matches` | 684,49 ms | 684,49 ms | 1 |
| `pessoa_pode_acessar_midia` | 277,67 ms | 277,67 ms | 1 |
| Assinatura Storage direta | 283,60 ms | 628,62 ms | 10 |
| `record_storage_event` | 267,12 ms | 712,63 ms | 10 |

Uma assinatura fria no Mobile portanto envolve aproximadamente uma chamada de
assinatura e uma chamada de auditoria, além da autorização interna do Storage.
Na amostra, o custo remoto de assinatura mais auditoria ficou em torno de
531 ms por mídia, sem contar a resolução anterior de referências quando ela é
necessária.

A normalização equivalente executada localmente não apresentou custo remoto;
os tempos de centenas de milissegundos medidos em PowerShell para mil
iterações são overhead do runner e não devem ser tratados como custo Dart.

## Storage e pg_stat_statements

Após a fixture, a consulta interna de objetos continuou sendo a mesma consulta
indexada por `(bucket_id, name)`:

- chamadas acumuladas: `1.488`;
- tempo acumulado: `977.222,15 ms`;
- média acumulada: `656,74 ms`.

O diagnóstico anterior tinha `1.434` chamadas e `972.077,81 ms`. A fixture
acrescentou chamadas, mas não alterou a conclusão: o custo total decorre
principalmente da repetição do fluxo por objeto, não de uma busca sem índice.

O índice atual de `storage.objects` para o lookup exato já existe, incluindo a
variante parcial para objetos não arquivados. Não foi identificado índice
backend ausente que justificasse migration.

## Duplicação e cache

Para uma única mídia, o fluxo frio exige:

- uma assinatura Storage;
- uma auditoria `record_storage_event`.

As dez assinaturas diretas produziram dez URLs e dez requests independentes.
Isso mede o comportamento do endpoint sem o cache Dart. O teste determinístico
do cliente com dez chamadas concorrentes para a mesma chave produziu:

| Cenário | Assinaturas | Auditorias |
|---|---:|---:|
| Antes da intervenção, fan-out concorrente | até 10 | até 10 |
| Depois da intervenção, mesma chave | 1 | 1 |
| Depois da intervenção, chamada sequencial em cache | 0 | 0 |

O teste confirmou também que a UI pode receber a URL antes do fim da auditoria.
A auditoria continua sendo iniciada uma vez; falhas são encaminhadas ao
callback de erro ou registradas no log.

O `RemoteFoto` usava `FutureBuilder` com `future: _resolveUrl()` criado no
`build`, o que era a principal fonte identificável de chamadas repetidas no
cliente. A correção Mobile foi aplicada em `StorageAccessService` e
`RemoteFoto`.

## Causa

O gargalo comprovado é o custo remoto por mídia e o fan-out do cliente:

- autorização Storage: aproximadamente `283,73 ms` no RPC isolado;
- assinatura: mediana `302,10 ms`;
- auditoria: mediana `263,16 ms`;
- resolução de referências legadas: `333,34 ms` para a chamada RPC;
- comparação de referência: `731,41 ms` na chamada RPC isolada.

Não foi comprovado que a normalização local seja o problema. Também não foi
comprovada policy Storage incorreta ou falta de índice. A consulta de objetos
possui índice adequado.

## Decisão

Nenhuma correção backend foi aplicada. A API instalada `storage_client 2.5.7`
foi avaliada e oferece `createSignedUrlsResult`. Ela não foi introduzida nesta
intervenção porque os consumidores atuais resolvem uma referência por widget e
a auditoria é obrigatória por emissão; usar lote exigiria refatorar o contrato
dos consumidores e a correlação dos eventos. A intervenção mínima aplicada
ficou no cliente:

1. resolver cada chave uma única vez por tela/lista;
2. manter o Future fora do `build`;
3. deduplicar chamadas concorrentes para a mesma chave;
4. manter a auditoria iniciada sem bloquear a apresentação em `RemoteFoto`.

Essas alterações ficaram limitadas ao Mobile. Nenhum backend, Web, dado
histórico, migration ou build foi alterado.

## Limitações

- A medição foi de uma mídia sintética e não representa todos os tamanhos ou
  caminhos históricos.
- O tempo de `storage.objects` em `pg_stat_statements` é acumulado do projeto e
  não permite separar todas as chamadas antigas por origem.
- Nao houve instrumentação de navegador/Web.
- O teste de concorrência foi determinístico para uma chave e dez chamadas;
  não representa uma lista inteira com chaves distintas.
- Nao foi gerado build.
