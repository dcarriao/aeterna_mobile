# M.18.0 — Preparação de implantação backend

## Regra desta subetapa

Nenhuma migration, fixture persistente, secret, Edge Function ou flag foi
alterada nesta preparação. As instruções abaixo registram o que ainda precisa
ser implantado e o que pode ser executado sem intervenção das lojas.

## Componentes pendentes

### Apple

- `supabase/functions/_shared/apple_storekit.ts`
- `supabase/functions/apple-transaction/index.ts`
- `supabase/functions/apple-notifications/index.ts`
- `supabase/functions/apple-reconcile/index.ts`
- migration já aplicada: `20261228100000_m15_apple_storekit.sql`
- purchase guard já aplicado: `20261228103000_m15_apple_purchase_guard.sql`

Secrets Edge Functions:
`APPLE_ISSUER_ID`, `APPLE_IN_APP_PURCHASE_KEY_ID`,
`APPLE_IN_APP_PURCHASE_KEY_P8`, `APPLE_ROOT_CA_CERTS_B64`,
`M15_RECONCILIATION_SECRET`.

### Google

- `supabase/functions/_shared/google_play.ts`
- `supabase/functions/google-purchase/index.ts`
- `supabase/functions/google-rtdn/index.ts`
- `supabase/functions/google-reconcile/index.ts`
- migration já aplicada: `20261229100000_m16_google_play_billing.sql`
- rollback existente, não executar: `20261229100000_m16_google_play_billing_rollback.sql`

Secrets Edge Functions:
`GOOGLE_PLAY_SERVICE_ACCOUNT_JSON`, `GOOGLE_PUBSUB_AUDIENCE`,
`GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL` quando aplicável e
`M16_RECONCILIATION_SECRET`.

### Dependências compartilhadas

O runtime das funções também requer as variáveis Supabase padrão do projeto:
`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` e `SUPABASE_ANON_KEY` conforme a
função. Não substituir service role por chave client-side. As funções Apple
usam `@apple/app-store-server-library` `3.1.0`; o Android usa Billing Library
`9.2.1`, já compilada em debug na M.16.

## Sequência de deploy, somente quando autorizado

1. Confirmar produtos, contas, endpoints e secrets externamente sem expor os
   valores.
2. Fazer deploy das funções Apple e Google no projeto
   `zfpvfljmnlgsqiqdxmka`, sem executar migrations novas.
3. Testar health/erro de autenticação dos endpoints sem transação persistente.
4. Executar a matriz sandbox/teste com todos os controles M.14, Apple e Google
   desligados inicialmente.
5. Conferir logs, idempotência, isolamento de conta, ambiente e ausência de
   benefícios não autorizados.
6. Fazer limpeza das fixtures por seus IDs de operação e confirmar zero linhas
   persistentes de teste.
7. Ativar mapeamentos e flags de teste em operação separada, com registro de
   quem, quando, ambiente e rollback. Produção continua desligada.

Comandos de referência para o operador, não executados na M.18.0:

```text
supabase functions deploy apple-transaction --project-ref zfpvfljmnlgsqiqdxmka
supabase functions deploy apple-notifications --project-ref zfpvfljmnlgsqiqdxmka
supabase functions deploy apple-reconcile --project-ref zfpvfljmnlgsqiqdxmka
supabase functions deploy google-purchase --project-ref zfpvfljmnlgsqiqdxmka
supabase functions deploy google-rtdn --project-ref zfpvfljmnlgsqiqdxmka
supabase functions deploy google-reconcile --project-ref zfpvfljmnlgsqiqdxmka
```

## Autonomia e intervenção externa

Pode ser executado autonomamente: revisão estática das funções, conferência de
nomes de secrets sem valores, preparação de comandos, testes Flutter/Android já
contratuais e verificação de flags sem mutação real.

Exige proprietário/operador autorizado: criação e leitura de credenciais Apple
e Google, configuração de lojas, Pub/Sub, secrets no projeto, deploy com acesso
ao projeto, instalação de builds, ativação de mappings e qualquer operação que
possa conceder benefício.

Não executar `supabase db push`, migrations de rollback, alteração de flags,
criação de produtos, publicação ou rotinas destrutivas nesta subetapa.
