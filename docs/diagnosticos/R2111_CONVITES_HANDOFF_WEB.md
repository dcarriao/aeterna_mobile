# R21.11 — Handoff de convites

## Resolução autenticada

```text
resolver_convite_familiar_autenticado(p_token text) returns jsonb
```

Executável somente por `authenticated` e `service_role`. `anon` e `public`
não possuem execução.

Retorno autorizado:

```json
{
  "status": "pendente",
  "convite_id": 123,
  "requires_identity_confirmation": false,
  "can_request_confirmation": false,
  "can_accept": true,
  "can_decline": true,
  "expira_em": "2026-12-21T00:00:00Z",
  "canal": "email"
}
```

Para convite manual sem e-mail, o retorno é `identidade_pendente`, sem nome,
e-mail, pessoa ou conteúdo familiar. A posse do token não concede acesso.

Erros estáveis: `authenticated_session_required`,
`family_invitation_not_found`, `family_invitation_recipient_required`,
`family_invitation_expired`, `family_invitation_revoked`.

## Confirmação manual

```text
solicitar_confirmacao_identidade_convite(p_convite_id bigint)
listar_confirmacoes_identidade_convite()
confirmar_identidade_convite(p_solicitacao_id bigint)
```

O solicitante autenticado cria uma solicitação. Somente o responsável
`usuario_origem_id` vê e confirma a solicitação. A confirmação é vinculada à
solicitação, ao `auth_user_id` do solicitante e à pessoa canônica cadastrada.
Quando o bridge já criou uma pessoa provisória para o mesmo Auth, ela é
inativada com `merged_into_id`; o `auth_user_id` passa para a pessoa canônica.

Confirmação e aceite continuam operações separadas.

## Emissão manual

```text
criar_convite_familiar_transacional(
  p_email_destino text default null,
  p_pessoa_id bigint default null,
  p_tipo_conteudo_alvo text default null,
  p_conteudo_id_alvo bigint default null,
  p_papel_sugerido text default null
)
```

Para WhatsApp sem e-mail, `p_email_destino` é `null` e `p_pessoa_id` deve
identificar uma pessoa humana canônica autorizada. O retorno contém
`link_mobile` e `canal=whatsapp`. O aplicativo abre o WhatsApp, mas não envia
mensagem automaticamente.

## Aceite e revogação

```text
aceitar_convite_familiar_transacional(p_convite_id bigint)
recusar_convite_familiar_transacional(p_convite_id bigint)
revogar_convite_familiar_transacional(p_convite_id bigint)
```

O aceite revalida sessão, pessoa, estado, revogação e expiração. Repetir o
aceite pelo mesmo destinatário retorna `already_accepted=true`. Revogação só
pode ser feita pelo emissor.

## HTTPS

O backend lê `configuracoes.chave = 'convites_public_base_url'`. A configuração
deve conter somente a base, por exemplo:

```text
https://www.aeternalegado.com.br/convite
```

O backend só retorna `link` HTTPS quando essa chave estiver configurada. Não há
seed nem declaração de disponibilidade da rota. Enquanto a publicação Web não
for confirmada, o contrato continua entregando somente `link_mobile`.

Deep link preservado:

```text
aeterna://convite?token=TOKEN
```

## Segurança

- Tokens novos possuem `token_digest`, expiração de sete dias e digest SHA-256.
- Convites legados continuam resolvíveis pelo token antigo durante a transição.
- A listagem autenticada retorna `token=null`.
- O token não é registrado no diagnóstico Mobile.
- A resolução não aceita, cria vínculo, concede conteúdo ou ativa identidade.
- A emissão usa lock transacional por emissor e destinatário para evitar
  duplicação concorrente.
