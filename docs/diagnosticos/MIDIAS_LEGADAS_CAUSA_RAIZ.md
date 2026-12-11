# Midias legadas — causa raiz da indisponibilidade

## Estado da investigacao

Investigacao executada em modo somente leitura, sem migration, upload, delete,
alteracao de referencia, alteracao de policy, build ou publicacao.

- Pagamentos e M.18: suspensos operacionalmente para esta investigacao.
- Conta analisada: pessoa canonica `pessoas.id=5`.
- Identidade Auth correspondente: `pessoas.auth_user_id` existe em `auth.users`,
  nao esta excluida e possui login Auth recente.
- Nao foi usado `service_role` para simular sessao de proprietario.
- Nao foi criada sessao, redefinida senha ou solicitado novo console ao
  responsavel.
- A correcao posterior foi implantada no commit `c0ff762`; a homologacao web
  autenticada ainda esta pendente.

## Conclusao executiva

### Causa raiz efetivamente identificada

A indisponibilidade principal e um **defeito no contrato compartilhado de
autorizacao do Storage**, introduzido pelo fechamento das policies JWT/RLS:

1. Os objetos legados de `usuario_2` e `usuario_5` ainda aparecem em
   `storage.objects`, mas os objetos representativos analisados possuem
   `owner_id is null`.
2. A policy efetiva de leitura permite acesso direto somente quando
   `owner_id = auth.uid()`. Esse caminho nao funciona para esses objetos.
3. O caminho alternativo chama `pessoa_pode_acessar_midia(bucket, name)`, que
   compara literalmente `f.caminho_arquivo`/`v.caminho_arquivo` com
   `storage.objects.name`.
4. As referencias historicas persistidas sao, em sua maioria, URLs completas
   `.../storage/v1/object/public/...`, enquanto `storage.objects.name` contem
   somente o caminho relativo. As referencias com separador Windows tambem nao
   sao iguais ao nome canonico.
5. Na amostra da conta, foram encontradas 37 referencias de fotos/videos e
   **zero correspondencias exatas** entre `caminho_arquivo` e
   `storage.objects.name`.
6. Avatares de `pessoas`, fotos de `memoriais` e fallback de avatar de pet nao
   sao considerados pela funcao `pessoa_pode_acessar_midia`; ela so percorre
   `memoria_fotos` e `memoria_videos`.

Consequentemente, a chamada autenticada de `createSignedUrl` encontra um objeto
que existe no catalogo, mas que nao e visivel para a policy da sessao. O
Storage retorna a forma indistinguivel de objeto nao encontrado, coerente com
o diagnostico web `HTTP 400`, `statusCode interno 404`, categoria
`missing-object`. Isso nao prova exclusao fisica.

### Causas secundarias confirmadas

- Sete referencias legadas continuam sem objeto correspondente no inventario
  atual: cinco fotos e dois videos. A ausencia ja havia sido registrada pela
  M.2.R depois da normalizacao; nao e apenas uma diferenca de barra ou URL.
- A normalizacao do cliente mobile nao converte `\\` para `/` e nao remove
  corretamente alguns prefixos relativos legados.
- A normalizacao React converte URLs completas, mas nao converte o separador
  Windows em referencias relativas. Uma referencia relativa de video pode cair
  no bucket fallback `fotos`.
- O antigo Streamlit usava `SUPABASE_SERVICE_KEY` e `get_public_url`. Com os
  buckets agora privados, esse contrato legado nao e um mecanismo valido de
  leitura para o cliente.

## Evidencia historica

### Backup e inventario

O backup somente leitura `D:\aeterna_backups\m2.1c-pre-rls-20261209-123440`
contém:

- 58 objetos;
- 163.437.084 bytes de metadata;
- 163.437.084 bytes baixados;
- checksums verificados;
- buckets `fotos`, `perfis` e `videos`;
- manifesto criptografado e 58 blobs criptografados.

O arquivo `manifest.enc` nao foi aberto porque a chave esta fora do repositorio,
no Credential Manager (`aeterna-storage-backup-key`), e a investigacao nao
precisa extrair essa credencial. Nao foi feito novo backup.

O relatorio M.2.R registra, apos a normalizacao ja aprovada:

- 58 objetos fisicos catalogados;
- 39 objetos atribuidos;
- 19 objetos sem propriedade comprovada;
- 7 referencias `missing_object` persistidas sem objeto correspondente;
- nenhum objeto removido ou alterado.

No estado live consultado agora:

| Bucket | Objetos catalogados | Bytes em metadata |
|---|---:|---:|
| `fotos` | 67 | 162.327.670 |
| `videos` | 11 | 1.109.967 |
| `perfis` | 0 | 0 |

Os 20 objetos adicionais em relacao ao inventario historico incluem objetos de
testes posteriores. A diferenca de contagem nao foi tratada como exclusao ou
restauracao de qualquer arquivo historico.

Para os caminhos `usuario_2/%` ou `usuario_5/%` atualmente catalogados:

| Medida | Resultado |
|---|---:|
| Objetos em `fotos` | 46 |
| Objetos em `videos` | 1 |
| Com `owner_id` nulo | 47 |
| Com `owner_id` preenchido | 0 |

### Identidade

Consulta administrativa confirmou:

- `pessoas.id=5` e conta humana ativa;
- `pessoas.auth_user_id` preenchido;
- o mesmo UUID existe em `auth.users`;
- `auth.users.deleted_at is null`;
- existem eventos recentes `auth_login=success` para a pessoa 5.

Nao ha evidencia de que a associacao canonica de Darlan esteja quebrada. A
identidade e reconhecida no banco; o bloqueio ocorre na visibilidade do objeto
Storage e no contrato de caminho.

## Matriz de evidencias da amostra

Os caminhos completos foram reduzidos ao formato bucket/caminho para nao
reproduzir URLs persistidas inteiras. `storage.objects` comprova somente a
existencia do registro metadata; a coluna de existencia fisica informa quando
a Storage API administrativa foi ou nao chamada.

| Objeto real e referencia | Manifesto historico | `storage.objects` atual | Storage API fisica | Referencia de dominio | Bucket/caminho interpretado | Autorizacao | URL assinada/download |
|---|---|---|---|---|---|---|---|
| Avatar pessoa 5 | Coberto pelo inventario/backup historico; pareamento do manifesto criptografado nao aberto | Existe em `fotos`, 246.416 bytes, `owner_id` nulo | Nao verificado: chave Storage administrativa nao esta disponivel no ambiente | `pessoas.id=5.foto_perfil` | `fotos/usuario_5/app_mobile/perfil_...jpg` | Negada pela policy: owner nulo e a funcao nao consulta `pessoas` | Nao executado sem sessao legitima |
| Avatar pet pessoa 21 | Coberto pelo inventario/backup historico; pareamento individual nao aberto | Existe em `fotos`, 361.288 bytes, `owner_id` nulo | Nao verificado | `pessoas.id=21.foto_perfil`, pessoa criada pela conta analisada | `fotos/usuario_5/app_mobile/perfil_...pet_...jpg` | Negada pela mesma lacuna; funcao nao consulta avatars de `pessoas` | Nao executado |
| Foto do memorial 1 | Coberta pelo inventario/backup historico; pareamento individual nao aberto | Existe em `fotos`, 6.197.251 bytes, `owner_id` nulo | Nao verificado | `memoriais.id=1.foto_perfil` | `fotos/usuario_2/memoriais/20260701_...png` | Negada; funcao nao consulta `memoriais` | Nao executado |
| Foto da memoria/foto 10 | Referencia presente no historico operacional | Existe em `fotos`, 851.884 bytes, `owner_id` nulo | Nao verificado | `fotos.id=10`, ligada a `memorias.id=22`, dona 5 | URL normalizada para `fotos/usuario_2/app_mobile/...jpg` | Negada: URL persistida nao e igual ao `name` relativo | Nao executado |
| Foto da memoria/foto 41 | Posterior ao conjunto historico original; presente no estado live | Existe em `fotos`, 2.038.889 bytes, `owner_id` nulo | Nao verificado | `fotos.id=41`, ligada a memoria da conta 5 | `fotos/usuario_5/app_mobile/...jpg` | Negada: mesma divergencia URL completa versus nome relativo | Nao executado |
| Video/video 4 | Referencia historica operacional | Existe em `videos`, 1.109.711 bytes, `owner_id` nulo, metadata `text/plain` | Nao verificado | `videos.id=4`, referencia de video legada | `videos/usuario_2/memorias/...mp4` | Negada: referencia persistida e URL completa nao igualam `name` | Nao executado |
| Video/video 7 | Posterior ao conjunto historico original; presente no estado live | Existe em `fotos`, 1.247.815 bytes, `owner_id` nulo | Nao verificado | `videos.id=7`, ligado a memoria, mas URL aponta para bucket `fotos` | `fotos/usuario_5/app_mobile/...mov` | Negada; alem da divergencia de URL, tabela `videos` e bucket fisico divergem | Nao executado |
| Foto/foto 1 | `missing_object` confirmado na M.2.R | Ausente; caminho normalizado nao aparece em `storage.objects` | Nao verificavel como download; ausencia catalogada | `fotos.id=1`, dona 5 | `fotos/usuario_2/20260614_...jpg` | Nao aplicavel: objeto nao catalogado | Nao executado |
| Videos/video 2 e 3 | `missing_object` confirmado na M.2.R | Ausentes; referencias legadas nao aparecem em `storage.objects` | Nao verificavel como download | `videos.id=2` e `3`, dono 5 | Referencias relativas com separador Windows | Nao aplicavel: objeto nao catalogado | Nao executado |

### Resultado agregado da amostra da conta

| Verificacao | Resultado |
|---|---|
| Referencias atuais de fotos/videos consideradas | 37 |
| Correspondencias exatas `caminho_arquivo = storage.objects.name` | 0 |
| Referencias com objeto catalogado apos normalizacao | 30 |
| Referencias sem objeto catalogado | 7 |
| Objetos legados da conta com `owner_id` preenchido | 0 |
| Objetos de avatar/memorial contemplados por `pessoa_pode_acessar_midia` | 0 |
| Sessao JWT legitima disponivel para `createSignedUrl` | Nao |
| Downloads efetivos autorizados executados | Nao |

Os 30 objetos catalogados nao devem ser classificados como fisicamente
existentes sem a verificacao administrativa da Storage API. A catalogacao
prova que o Postgres conhece o objeto e preserva seus metadados; nao substitui
um GET administrativo com checksum/tamanho.

## Policies e funcoes efetivas

As policies live de `storage.objects` observadas sao:

```text
m21c_storage_authenticated_select
  owner_id = auth.uid()::text
  or pessoa_pode_acessar_midia(bucket_id, name)
```

As funcoes live relevantes sao:

- `pessoa_autenticada_id()` resolve `pessoas.auth_user_id = auth.uid()` ou
  `pessoas.auth_id = auth.uid()::text`;
- `pessoa_pode_acessar_memoria()` considera dono, permissoes, comunidade,
  suspensao e protecao de menores;
- `pessoa_pode_acessar_midia(bucket,path)` percorre apenas
  `memorias -> memoria_fotos -> fotos` e
  `memorias -> memoria_videos -> videos`, comparando o path literalmente;
- `pessoa_pode_acessar_midia()` nao resolve `pessoas.foto_perfil`,
  `memoriais.foto_perfil`, contribuicoes ou referencias normalizadas.

A remocao das policies anon foi efetiva e os buckets atuais `fotos`, `videos`,
`perfis` e `aeterna-freezes` estao privados. Isso fechou o acesso publico, mas
nao criou um resolvedor retrocompativel para os 58 objetos historicos.

## Comparacao dos contratos

### Streamlit legado

`D:\aeterna\utils\storage.py` usava `SUPABASE_SERVICE_KEY` no servidor e
`get_public_url(path)` apos uploads. Os paths de upload eram
`usuario_<id>/<pasta>/<arquivo>`. Esse contrato podia funcionar enquanto o
bucket era publico ou enquanto o servidor usava service role; nao e um contrato
seguro para leitura no browser apos privatizacao.

Nao foram encontrados valores de referencias de dominio apontando para
`github.com` ou `raw.githubusercontent.com` nas tabelas consultadas.

### Mobile atual

`lib/services/storage_access_service.dart` usa `createSignedUrl` com a sessao
Auth, normaliza URLs completas e registra `url_issued`. A normalizacao nao
troca `\\` por `/` e nao trata todos os paths relativos legados. O mobile
tambem passa bucket fixo em alguns consumidores, enquanto referencias antigas
podem apontar para outro bucket.

### React web

`D:\aeterna\web\src\features\media\signedUrlService.ts` melhora a leitura de
URLs completas: extrai bucket e caminho do URL e faz decode dos segmentos. Ele
nao corrige separadores Windows em paths relativos.

`memoryService.ts` assina fotos e videos por `getSignedMediaUrl('fotos', path)`;
URLs completas conseguem substituir o fallback pelo bucket contido no URL,
mas paths relativos de video podem cair no fallback `fotos`.

`peopleService.ts`, `memorialService.ts` e `ProfilePage.tsx` tentam assinar
avatars e fotos de memoriais. Esses pedidos falham no backend porque a policy
nao autoriza essas tabelas de referencia.

Portanto, o React possui problemas secundarios de normalizacao, mas a falha que
atinge simultaneamente avatar, memoria, memorial, pessoa, pet e video e
compartilhada com o mobile: o contrato RLS do backend nao traduz referencia
historica em objeto Storage autorizado.

### GitHub

Consulta atual da API GitHub indicou os repositorios
`dcarriao/aeterna` e `dcarriao/aeterna_mobile` como publicos no momento da
investigacao. Isso diverge da afirmacao historica de privatizacao; nao e
possivel reconstruir aqui o estado de cada instante passado. A consulta das
referencias de dominio nao encontrou URLs GitHub/raw. Nao ha evidencia de que a
privatizacao dos repositorios tenha causado a indisponibilidade das midias
Storage analisadas.

## Logs e verificacoes autenticadas

O banco possui `security_access_audit` e `record_storage_event`, mas os eventos
disponiveis nao sao logs de erro do Storage:

- existem 4 eventos `url_issued`, todos de fixtures sinteticas e caminho
  `fotos/fake`;
- nao ha evento `url_issued` da pessoa 5;
- os eventos `INSERT/DELETE` existentes sao de fixtures `m29/...`;
- nao existe, via os recursos MCP disponiveis, um stream de logs HTTP do
  Storage para correlacionar os 12 retornos web por request ID.

Nao havia sessao Auth legitima do proprietario neste ambiente. Por isso nao foi
executado `createSignedUrl` nem download com JWT. Essa limitacao impede afirmar
que um objeto catalogado foi baixado com sucesso e impede declarar a
recuperacao aprovada. A funcao e as policies foram avaliadas estaticamente e
por comparacao de dados; nao foi fabricada uma sessao para obter um resultado.

Tambem nao havia `SUPABASE_STORAGE_KEY` exposta no processo local para chamar a
Storage API administrativa. A Storage API fisica permanece uma verificacao
pendente; nenhuma ausencia fisica foi inferida apenas por `storage.objects`.

## Classificacao dos problemas

| Classe | Evidencia | Classificacao |
|---|---|---|
| Objeto fisicamente inexistente | 7 referencias `missing_object` na M.2.R e ausentes do catalogo live | Confirmado no catalogo; fisico nao rechecado por API |
| Referencia persistida incorreta | URLs completas, prefixos de bucket e separadores Windows | Confirmado |
| Bucket/caminho incorreto | Video 7 aponta tabela `videos` para objeto no bucket `fotos`; video relativo usa formatos antigos | Confirmado |
| Codificacao/separador | `\\` em 7 referencias | Confirmado para o formato; nos 7 casos objeto tambem esta ausente |
| Objeto existente mas inacessivel por RLS | owner nulo e comparacao literal sem correspondencia | Causa raiz confirmada por policy/dados |
| Identidade legada versus Auth | pessoa 5 e Auth UUID associados corretamente | Nao e a causa primaria desta conta |
| Problema de propriedade | owner_id nulo; propriedade de dominio existe para varios objetos, mas nao e consultada pela policy | Causa contribuinte confirmada |
| GitHub privatizado | zero referencias GitHub; repositorios observados publicos agora | Sem evidencia causal |
| Erro exclusivo React | normalizacao de paths relativos incompleta | Secundario, nao explica todos os casos |
| Incompatibilidade compartilhada web/mobile | RLS exige nome relativo exato e omite avatars/memoriais | Causa compartilhada confirmada |

## Correcao implementada

Qualquer alteracao deve ser feita somente no projeto mobile/Supabase, nunca no
backend do projeto web.

### Alteracao aplicada

1. Foi criado um resolvedor server-side de referencia Storage que converte URL
   completa, prefixo de bucket e separador legado em `(bucket, object_name)` sem
   alterar a referencia persistida durante a primeira fase.
2. O resolvedor e usado na autorizacao e compara o resultado canonico com
   `storage.objects.bucket_id/name`.
3. Fotos/videos sao autorizados pelo owner canonico das tabelas de dominio e pelas
   regras de memoria compartilhada, nunca por `usuario_2`/`usuario_5` no path.
4. Foi definida autorizacao explicita de `pessoas.foto_perfil` e
   `memoriais.foto_perfil`, respeitando pessoa visivel, memorial proprio,
   colaboracao, vinculo, bloqueio e protecao de menores.
5. Contribuicoes aprovadas sao tratadas somente pela regra de acesso ao memorial e
   sem transformar o contribuidor em owner do objeto.
6. Objetos sem propriedade comprovada permanecem fora de qualquer autorizacao
   automatica; o caminho nao pode ser usado para atribuir ownership.

### Evidencias da implementacao

- 47 objetos de `usuario_2`/`usuario_5` catalogados com owner nulo;
- zero das 37 referencias de fotos/videos da conta com igualdade literal;
- avatars e memoriais fora da funcao de autorizacao;
- 30 referencias apontando para objetos catalogados apos normalizacao;
- identidade Auth canonica da pessoa 5 valida;
- falha reproducivel conceitualmente em ambos web e mobile pela mesma policy.
- migration aplicada pela Management API: `20261230100000_legacy_media_reference_resolution.sql`;
- rollback versionado em `20261230100000_legacy_media_reference_resolution_rollback.sql`;
- validacao administrativa do resolvedor: 45 referencias processadas, 38
  correspondencias catalogadas e 7 ausentes, mantendo os totais M.2.R;
- policy `m21c_storage_authenticated_select` preservada, agora usando a nova
  implementacao de `pessoa_pode_acessar_midia`.

### Impacto e riscos

- Impacto positivo: pode recuperar acesso autorizado sem mover ou recriar os
  objetos; corrige web e mobile pelo mesmo contrato.
- Impacto no mobile: `createSignedUrl` passa a resolver bucket e caminho antes
  da assinatura, inclusive URLs historicas e separadores `\\`.
- Impacto no web: os consumidores atuais podem continuar solicitando URLs, mas
  devem usar bucket/path retornados pelo backend ou corrigir o parser relativo.
- Risco principal: abrir objeto para pessoa nao autorizada se a regra de
  dominio for ampla demais.
- Risco de propriedade: path legado nao e prova de titularidade; nao deve ser
  convertido em owner automaticamente.

### Criterios de aceite

- Para uma sessao Auth legitima da pessoa 5, gerar e baixar com sucesso os
  objetos catalogados da amostra: avatar, pet, memorial, foto de memoria e
  video, quando a regra de acesso permitir.
- Rejeitar com resultado equivalente os mesmos objetos para outra conta sem
  permissao.
- Confirmar que uma referencia ausente continua indisponivel sem criar objeto.
- Confirmar que nenhum objeto, referencia, owner ou bucket foi alterado.
- Confirmar preservacao integral dos 19 objetos sem propriedade comprovada.
- Executar teste por tabela: `pessoas`, `memoriais`, `fotos`, `videos`,
  `contribuicoes`, memoria compartilhada, bloqueio e menor protegido.

### Reversao

- Entregar a alteracao em migration reversivel apenas no projeto mobile.
- Desabilitar a nova funcao/policy ou restaurar a definicao anterior em caso de
  falha, sem executar `storage.remove`, update de referencias ou update de
  owners.
- Preservar a tabela de evidencias e os logs de autorizacao.
- Revalidar os flags de pagamentos, exclusao, freeze e preservacao como
  desabilitados.

## Bloqueios e validacao pendente

1. Ainda nao foi possivel verificar existencia fisica por Storage API
   administrativa; a validacao realizada continua sendo de metadata
   `storage.objects`.
2. Ainda nao foi possivel executar assinatura/download com JWT legitimo do
   proprietario: nao havia sessao Auth disponivel e nenhuma foi fabricada.
3. Nao foi possivel correlacionar os 12 requests web com logs HTTP do Storage;
   o MCP nao expoe esse stream e o audit table nao registra falhas de leitura.
4. O manifesto historico individual nao foi decriptado; o resumo e os
   relatorios M.2/M.2.R foram usados, sem recuperar a credencial do backup.
5. Nao foi feita comparacao byte-a-byte/hash entre o backup e Storage atual.

Esses bloqueios nao impedem a determinacao da causa de autorizacao: ela esta
demonstrada pela policy live, pela funcao live, pelos dados reais e pela
igualdade exata nula das referencias. Eles impedem somente declarar existencia
fisica comprovada e recuperacao autenticada aprovada.

## Parecer atualizado

As midias historicas nao devem ser consideradas excluidas. A evidencia mostra
que uma parte relevante permanece catalogada, mas esta inacessivel porque o
fechamento anon -> JWT/RLS foi aplicado sem um contrato retrocompativel de
normalizacao e autorizacao das referencias legadas. Sete referencias ja eram
ausentes no inventario M.2.R e devem ser tratadas separadamente.

A correcao backend compartilhada foi aplicada somente no projeto mobile/Supabase.
Nenhum objeto, referencia, owner ou bucket foi alterado. A recuperacao ainda nao
esta aprovada: exige teste autenticado pelo web com a conta autorizada e
confirmacao de download dos mesmos objetos historicos.
