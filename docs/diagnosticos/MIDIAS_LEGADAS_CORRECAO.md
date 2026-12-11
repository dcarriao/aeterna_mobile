# Midias legadas — correcao implantada

## Estado

Implementacao concluida no projeto mobile/Supabase. Pagamentos, M.18,
funcionalidades novas, rotinas destrutivas e builds permanecem suspensos.

- Migration aplicada via Supabase Management API com a credencial local
  `SupabaseManagement-aeterna`.
- Commit da implementacao: `c0ff762` (`Restore authorized access to legacy media`).
- Migration: `supabase/migrations/20261230100000_legacy_media_reference_resolution.sql`.
- Rollback: `supabase/migrations/20261230100000_legacy_media_reference_resolution_rollback.sql`.
- Nenhuma referencia persistida foi regravada.
- Nenhum objeto foi excluido, movido, recriado ou substituido.
- Nenhum `owner_id` foi preenchido.
- Buckets continuam privados e as policies anon continuam removidas.
- Versao permanece `1.0.0+81`; nenhum build foi gerado nesta etapa.

## Causa corrigida

A policy de leitura aceitava `owner_id = auth.uid()` ou uma funcao que comparava
literalmente uma URL persistida com `storage.objects.name`. Os objetos legados
tinham `owner_id` nulo e as referencias continham URLs publicas completas,
prefixos de bucket, URLs assinadas persistidas ou separadores Windows. Avatares
de pessoas e fotos de memoriais tambem nao eram contemplados pela funcao.

A migration introduz resolucao canonica em tempo de autorizacao e amplia a
autorizacao somente quando existe vinculo de dominio comprovado. O caminho
legado nunca e usado como prova de ownership.

## Funcoes implantadas

- `public.storage_url_decode(text) returns text`
- `public.storage_canonical_reference(text, text) returns table(bucket_id text, object_path text)`
- `public.storage_reference_matches(text, text, text, text) returns boolean`
- `public.pessoa_pode_acessar_midia(text, text) returns boolean`

As tres primeiras funcoes resolvem referencias; a ultima aplica autorizacao.
Todas sao `SECURITY DEFINER`, usam `search_path = public, pg_temp`, e possuem
execucao concedida a `authenticated` e `service_role`, nunca a `anon`.

## Regras de autorizacao

1. `fotos.usuario_id` e `videos.usuario_id` autorizam o owner canonico mesmo
   quando `storage.objects.owner_id` e nulo.
2. Fotos e videos ligados a uma memoria usam
   `pessoa_pode_acessar_memoria`, preservando billing, compartilhamento,
   comunidade, bloqueios, suspensao e protecao de menores.
3. Compartilhamento direto de foto/video exige `conteudo_permissoes` com papel
   `participante` ou `compartilhado`, sem bloqueio e com a verificacao de menor.
4. Avatar de pessoa exige a pessoa autenticada, pessoa criada pelo ator ou
   relacao de pessoas visivel, sem bloqueio em qualquer direcao.
5. Foto de memorial exige memorial proprio, colaboracao explicita ou vinculo
   em `memorial_pessoas`.
6. Midia de contribuicao exige status `aprovado` e owner/memorial autorizado.
7. Nenhuma regra usa `usuario_2`, `usuario_5`, basename ou correspondencia
   aproximada para conceder acesso.

## Validacao executada

Consulta administrativa usando as referencias reais da amostra da investigacao:

| Medida | Resultado |
|---|---:|
| Referencias processadas | 45 |
| Referencias de fotos/videos | 37 |
| Correspondencias catalogadas apos normalizacao | 38 |
| Correspondencias catalogadas de fotos/videos | 30 |
| Referencias ausentes | 7 |
| Objetos historicos da conta com owner Storage preenchido | 0 |
| Objetos/referencias/owners alterados | 0 |

Os sete ausentes continuam separados: cinco fotos e dois videos. Nao foram
restaurados nem removidos. A verificacao de existencia fisica pela Storage API e
o download com JWT real dependem da homologacao autenticada no web; nenhum
resultado administrativo foi tratado como prova de download.

Validacao mobile local:

- `flutter analyze`: 0 erros; warnings/info preexistentes permanecem.
- `flutter test test/storage_access_service_test.dart`: passou.
- Teste novo cobre URL publica, URL assinada, bucket incorporado, `%20` e
  separador Windows.

## Alteracoes mobile

Arquivos:

- `lib/services/storage_access_service.dart`: novo `StorageReference`,
  `resolveReference`, suporte a URLs public/sign/authenticated/download,
  prefixos `fotos/videos/perfis`, `\\`, query/token e bucket efetivo.
- `lib/widgets/remote_foto.dart`: nunca usa URL publica persistida diretamente;
  sempre solicita URL assinada.
- `lib/widgets/memory_card.dart`: preview de video sempre solicita assinatura.
- `lib/screens/memoria_detalhe_screen.dart`: video inline sempre solicita
  assinatura.
- `test/storage_access_service_test.dart`: contrato de resolucao e cache.

Nenhuma URL assinada e persistida no banco. A assinatura continua vinculada a
sessao e identidade usada na chave de cache.

## Preservacao

- Os 19 objetos sem propriedade comprovada nao receberam acesso automatico por
  caminho e nao receberam owner.
- As sete referencias ausentes nao foram excluidas nem alteradas.
- O rollback restaura a definicao anterior de `pessoa_pode_acessar_midia` e
  remove somente as funcoes novas; nao executa `storage.remove`.
- A policy `m21c_storage_authenticated_select` continua exigindo role
  `authenticated` e mantem a alternativa `owner_id = auth.uid()`.

## Pendencias

- O projeto web deve instalar/usar o contrato documentado em
  `MIDIAS_LEGADAS_INTEGRACAO_WEB.md`; o repositorio `D:\aeterna` nao foi
  modificado.
- O proprietario deve autenticar legitimamente no web e confirmar download dos
  mesmos objetos: avatar, pessoa/pet, memorial, foto de memoria e video.
- A Storage API administrativa deve confirmar fisicamente tamanho/hash quando
  a credencial operacional estiver disponivel, sem expor a chave.
- Depois da homologacao web, ainda serao necessarios build iOS e Android,
  instalacao e validacao mobile. Essa etapa foi deliberadamente suspensa.

## Ordem operacional atual

1. O proprietario valida no web autenticado os objetos historicos da amostra.
2. O proprietario registra sucesso/falha por categoria sem enviar tokens ou
   URLs assinadas completas.
3. Somente depois dessa confirmacao sera preparada uma nova versao de teste
   mobile. Nenhum build ou incremento de versao ocorreu nesta entrega.

## Criterio de aprovacao

A recuperacao somente sera considerada aprovada quando o web autenticado
conseguir gerar URL assinada e baixar cada objeto catalogado autorizado, rejeitar
uma conta sem permissao e confirmar que os sete ausentes continuam ausentes sem
criar objetos.
