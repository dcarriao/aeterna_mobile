# M.18.0 — Preparação operacional Apple

## Escopo e estado

Este documento prepara a homologação Apple da aEterna. Não cria produtos,
não altera o banco, não habilita cobrança e não solicita credenciais.

- App Apple ID: `6784800243`
- Bundle ID: `br.com.aeternalegado.app`
- Projeto Supabase: `zfpvfljmnlgsqiqdxmka`
- Endpoint de transação: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/apple-transaction`
- Endpoint de notificações: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/apple-notifications`
- Endpoint de reconciliação: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/apple-reconcile`
- Estado atual: 20 mapeamentos internos (10 produtos x `sandbox`/`production`), todos inativos.

## Catálogo no App Store Connect

Criar ou verificar **um** grupo de assinaturas auto-renováveis chamado
`aeterna_subscriptions`. Os níveis devem seguir a capacidade, do menor para o
maior, para que o upgrade/downgrade seja coerente no grupo:

| Nível | Produto mensal | Produto anual | Preço interno BR aprovado |
|---|---|---|---|
| 1 | `aeterna_200mb_monthly` | `aeterna_200mb_yearly` | R$ 9,99 / R$ 99,99 |
| 2 | `aeterna_500mb_monthly` | `aeterna_500mb_yearly` | R$ 19,99 / R$ 199,99 |
| 3 | `aeterna_1gb_monthly` | `aeterna_1gb_yearly` | R$ 29,99 / R$ 299,99 |
| 4 | `aeterna_2gb_monthly` | `aeterna_2gb_yearly` | R$ 39,99 / R$ 399,99 |
| 5 | `aeterna_unlimited_monthly` | `aeterna_unlimited_yearly` | R$ 59,99 / R$ 599,99 |

Os valores acima são o catálogo comercial interno aprovado. No App Store
Connect, selecionar os preços brasileiros equivalentes e conferir o preço
localizado efetivamente exibido; o backend continua usando
`billing_plan_prices`, nunca o texto de preço vindo do dispositivo.

Para cada produto, preencher título, descrição, duração, idioma português do
Brasil, disponibilidade no Brasil, informações de revisão, URL de suporte,
URL de marketing quando aplicável, termos e política de privacidade. Conferir
acordos comerciais, dados bancários e informações fiscais da conta antes de
submeter qualquer produto para revisão. Não habilitar Family Sharing sem uma
decisão comercial explícita; o contrato atual modela o espaço aEterna, não
compartilhamento de compra da Apple.

Não duplicar identificadores. Se um produto existir, apenas verificar seu
estado, grupo, duração, nível e preço.

## App Store Server API e JWS

Em App Store Connect, em Users and Access > Integrations > In-App Purchase,
criar uma chave de API com o menor acesso compatível com App Store Server API.
Registrar fora do repositório:

- `APPLE_ISSUER_ID`;
- `APPLE_IN_APP_PURCHASE_KEY_ID`;
- conteúdo integral do `.p8` em `APPLE_IN_APP_PURCHASE_KEY_P8`.

Baixar os certificados raiz oficiais em
`https://www.apple.com/certificateauthority/`, validar a cadeia conforme a
documentação Apple e fornecer os certificados necessários em base64 em
`APPLE_ROOT_CA_CERTS_B64`. Não usar certificado privado do cliente, certificado
de distribuição ou chave `.p8` no Flutter, Git, Codemagic ou chat.

O verificador implementado é `@apple/app-store-server-library` `3.1.0`:
`SignedDataVerifier` valida cadeia raiz, bundle ID, Apple App ID na produção,
ambiente e payload assinado. A API client usa a mesma credencial para histórico
de transações e status.

## Notifications V2

Configurar no App Store Connect, separadamente para produção e sandbox, o URL:

`https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/apple-notifications`

O endpoint aceita somente payload V2 autenticado, registra `notificationUUID`
de forma idempotente e encaminha estados ao processador M.14. Homologar
duplicidade e ordem invertida sem conceder benefício adicional.

## Segredos e controles backend

Configurar exclusivamente no ambiente das Edge Functions:

- `APPLE_ISSUER_ID`;
- `APPLE_IN_APP_PURCHASE_KEY_ID`;
- `APPLE_IN_APP_PURCHASE_KEY_P8`;
- `APPLE_ROOT_CA_CERTS_B64`;
- `M15_RECONCILIATION_SECRET`.

Os endpoints usam os segredos Supabase já fornecidos pelo runtime:
`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` e `SUPABASE_ANON_KEY` quando
necessários. O endpoint de reconciliação exige o header
`x-m15-reconciliation-secret`.

Antes de qualquer ativação, executar `apple-transaction`,
`apple-notifications` e `apple-reconcile` em ambiente de deploy com os flags de
processamento desabilitados. A reconciliação deve ser chamada manualmente e
auditada; não criar cron automático nesta etapa.

## Sandbox e ativação controlada

1. O proprietário cria os produtos/grupo e adiciona testadores Sandbox com
   contas Apple distintas das contas de produção.
2. A equipe instala um build iOS de teste assinado, autenticado na conta aEterna.
3. Executar a matriz Apple de `M18_VALIDATION_MATRIX.md`, sempre no ambiente
   sandbox e com produtos ainda inativos no banco.
4. Verificar JWS, `appAccountToken`, conta, produto, ambiente, eventos e
   ausência de benefício quando a validação falhar.
5. Limpar as fixtures e evidências de teste; não reutilizar transações em outra
   conta.
6. Somente após aprovação do proprietário, ativar individualmente os dez
   mapeamentos Apple sandbox em `billing_provider_products` e o controle
   sandbox correspondente. Isso exige operação controlada no banco, não faz
   parte da M.18.0.
7. Produção permanece desligada até M.18.10, revisão dos produtos e decisão
   comercial explícita.

## Responsabilidades

Autônomo após receber configurações já aprovadas: revisar endpoints, preparar
deploy, executar testes de contrato e conferir flags sem dados persistentes.

Exige o proprietário: App Store Connect, grupo/produtos/preços, contratos
comerciais, API key, certificados, URLs Notifications V2, testadores Sandbox,
instalação do build e qualquer ativação de mapeamento.
