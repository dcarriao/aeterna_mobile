# Contrato implantado — integracao web de midias legadas

Este documento descreve somente o contrato efetivamente implantado no projeto
Supabase pela migration
`20261230100000_legacy_media_reference_resolution.sql`. O repositorio web
`D:\aeterna` nao foi modificado.

Implementacao mobile/Supabase: commit `c0ff762`. A validacao autenticada por
sessao real ainda depende da execucao do web; nenhum build foi gerado.

## Causa raiz corrigida

Referencias historicas persistiam URLs publicas completas, paths relativos com
bucket, URLs assinadas e separadores Windows. A policy de Storage comparava o
valor bruto com `storage.objects.name`, que e apenas o caminho relativo. Os
objetos legados tambem tinham `owner_id` nulo. A correcao resolve a referencia
somente durante a autorizacao e usa ownership/vinculos das tabelas de dominio.

## Funcoes e policy implantadas

```text
public.storage_url_decode(text) returns text
public.storage_canonical_reference(text, text)
  returns table(bucket_id text, object_path text)
public.storage_reference_matches(text, text, text, text) returns boolean
public.pessoa_pode_acessar_midia(text, text) returns boolean
```

Assinaturas com nomes dos parametros:

```text
storage_url_decode(p_value text)
storage_canonical_reference(p_reference text, p_bucket_hint text default null)
storage_reference_matches(
  p_bucket text,
  p_path text,
  p_reference text,
  p_bucket_hint text default null
)
pessoa_pode_acessar_midia(p_bucket text, p_path text)
```

A policy existente permanece:

```text
m21c_storage_authenticated_select on storage.objects
for select to authenticated
using (owner_id = auth.uid()::text
       or pessoa_pode_acessar_midia(bucket_id, name))
```

Nao existe acesso anonimo. A migration substituiu a implementacao da funcao de
autorizacao e adicionou as funcoes de resolucao; nao alterou objetos, referencias
ou `owner_id`.

## Referencias aceitas

O resolvedor aceita, sem gravar uma nova forma:

1. URL publica do Supabase:
   `https://<projeto>.supabase.co/storage/v1/object/public/fotos/usuario_X/app_mobile/imagem.jpg`
2. URL autenticada:
   `https://<projeto>.supabase.co/storage/v1/object/authenticated/videos/usuario_X/video.mp4`
3. URL assinada persistida:
   `https://<projeto>.supabase.co/storage/v1/object/sign/fotos/usuario_X/imagem.jpg?token=...`
4. URL de download:
   `https://<projeto>.supabase.co/storage/v1/object/download/perfis/usuario_X/avatar.jpg`
5. Path relativo com bucket:
   `fotos/usuario_X/app_mobile/imagem.jpg`
6. Path relativo sem bucket, quando o consumidor fornecer `p_bucket_hint`:
   `usuario_X/app_mobile/imagem.jpg`
7. Path legado com separador Windows:
   `fotos/usuario_X\\app_mobile\\imagem.jpg`

Somente buckets `fotos`, `videos` e `perfis` sao aceitos pelo resolvedor. O
bucket presente no URL prevalece sobre o hint. Query string e fragmento sao
removidos. Cada segmento e decodificado, incluindo espacos codificados como
`%20`. `+` nao e convertido artificialmente em espaco.

O resultado e sempre:

```text
bucket_id = fotos | videos | perfis
object_path = caminho exato de storage.objects.name
```

Nao ha busca por basename, prefixo, tamanho aproximado ou similaridade.

## Procedimento correto no React

O cliente deve manter apenas a referencia persistida recebida do banco e
solicitar a assinatura no momento do uso:

```ts
const { bucket, path } = storageReference(rawReference, fallbackBucket)
const { data, error } = await supabase.storage
  .from(bucket)
  .createSignedUrl(path, 3600)
if (error) throw error
const signedUrl = data.signedUrl
```

Requisitos:

- `supabase.auth.getSession()` deve retornar sessao Auth valida;
- o JWT deve corresponder a `pessoas.auth_user_id` via
  `pessoa_autenticada_id()`;
- usar apenas a anon/publishable key no browser;
- nunca usar `SUPABASE_SERVICE_ROLE_KEY` no web;
- nunca persistir `signedUrl` ou o token no banco;
- descartar/cachear apenas em memoria pelo tempo de expiracao;
- ao receber 400/404, nao transformar a referencia nem criar objeto
  automaticamente.

No projeto web atual, os pontos a revisar sao:

- `web/src/features/media/signedUrlService.ts`: aplicar
  `replaceAll('\\\\', '/')` antes de identificar bucket/path; preservar bucket
  encontrado em URL completa; nao assinar URL publica diretamente.
- `web/src/features/memories/memoryService.ts`: passar a referencia bruta para
  `getSignedMediaUrl`; nao presumir `fotos` quando a referencia identificar
  `videos`.
- `web/src/features/people/peopleService.ts`:
  `withSignedAvatars` deve solicitar assinatura para `foto_perfil` bruto.
- `web/src/features/memorials/memorialService.ts`: o mesmo para
  `memoriais.foto_perfil` e contribuicoes.
- `web/src/pages/ProfilePage.tsx`: continuar assinando `foto_perfil`; nunca
  renderizar o URL publico persistido diretamente.

Essas sao alteracoes necessarias no cliente React, nao alteracoes realizadas
nesta entrega.

## Autorizacao por categoria

- Avatar do titular: pessoa autenticada.
- Avatar de pessoa/pet: pessoa propria, pessoa criada pelo ator ou pessoa
  ligada por relacionamento visivel, sem bloqueio.
- Foto/video proprio: `fotos.usuario_id`/`videos.usuario_id` corresponde ao
  `pessoa_autenticada_id()`.
- Memoria propria/compartilhada/comunidade: `pessoa_pode_acessar_memoria`, que
  conserva billing, papeis, comunidade, bloqueios, suspensao e protecao de
  menores; a media tambem passa por `minor_content_access_allowed('media', id)`.
- Compartilhamento direto: `conteudo_permissoes` com papel
  `participante`/`compartilhado`, sem bloqueio e com protecao de menor.
- Foto de memorial: owner, colaborador autorizado ou pessoa vinculada em
  `memorial_pessoas`.
- Contribuicao: somente `status='aprovado'` e owner/memorial autorizado.

`storage.objects.owner_id` nulo nao impede acesso quando a tabela de dominio
prova a relacao. O path `usuario_2` ou `usuario_5` sozinho nunca concede acesso.

## Exemplos anonimizados

| Referencia persistida | Bucket/path usado na assinatura |
|---|---|
| `.../object/public/fotos/usuario_N/app_mobile/avatar%20A.jpg` | `fotos`, `usuario_N/app_mobile/avatar A.jpg` |
| `fotos/usuario_N\\memorias\\imagem.jpg` | `fotos`, `usuario_N/memorias/imagem.jpg` |
| `.../object/sign/videos/usuario_N/video.mp4?token=redacted` | `videos`, `usuario_N/video.mp4` |
| `usuario_N/app_mobile/avatar.jpg` + hint `perfis` | `perfis`, `usuario_N/app_mobile/avatar.jpg` |

O exemplo nao comprova que o objeto exista; a assinatura somente sera emitida
se o objeto for visivel pela policy e existir no Storage.

## Erros e limites

- `401/403`: sessao ausente, expirada ou sem autenticacao suficiente.
- `400` com forma interna `404`: objeto nao visivel para o ator ou inexistente;
  o cliente nao deve distinguir isso como forma de enumeracao.
- Referencia ausente: permanece sem URL; nao fazer upload/restauracao automatica.
- Objeto catalogado em `storage.objects`: nao substitui download fisico bem
  sucedido; o teste deve baixar a URL assinada com uma sessao real.
- Os sete paths `missing_object` da M.2.R continuam pendentes e nao foram
  restaurados.
- A migration nao corrige automaticamente a policy de leitura da tabela
  `memoriais` nem outras consultas de dominio; o web deve manter seu fluxo de
  autorizacao de registros separado do fluxo de Storage.

## Criterios de aceite para o web

Com a sessao autentica da conta autorizada:

1. Assinar e baixar avatar do titular.
2. Assinar e baixar avatar de pessoa e pet visiveis.
3. Assinar e baixar foto de memorial autorizado.
4. Assinar e baixar foto e video de memoria propria.
5. Assinar e baixar memoria compartilhada individualmente e por comunidade.
6. Confirmar que uma conta sem permissao recebe falha sem URL.
7. Confirmar bloqueio, revogacao, suspensao e protecao de menor.
8. Confirmar que os sete paths ausentes continuam sem upload ou recriacao.
9. Confirmar que nenhuma URL assinada foi persistida.

A aprovacao deve registrar o objeto, bucket/path canonico, identidade Auth,
resultado de assinatura, HTTP de download e limpeza de cache. Nao registrar
tokens, URLs assinadas completas ou credenciais.
