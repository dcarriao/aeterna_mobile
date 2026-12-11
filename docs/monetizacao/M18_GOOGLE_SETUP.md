# M.18.0 — Preparação operacional Google Play

## Escopo e estado

Este documento prepara a homologação Google da aEterna. Não cria produtos,
não altera o banco, não habilita processamento e não solicita credenciais.

- Package: `br.com.aeternalegado.app`
- Projeto Supabase: `zfpvfljmnlgsqiqdxmka`
- Billing Library Android: `com.android.billingclient:billing:9.2.1`
- Compra: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/google-purchase`
- RTDN: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/google-rtdn`
- Reconciliação: `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/google-reconcile`
- Estado atual: 10 mapeamentos internos inativos; produção e teste desligados.

## Produtos e base plans

Verificar antes de criar. Não duplicar IDs. São cinco produtos, cada um com dois
base plans, totalizando dez mapeamentos:

| Produto | Base plans | Capacidade | Preço mensal / anual |
|---|---|---|---|
| `aeterna_200mb` | `monthly`, `yearly` | 200 MB | R$ 9,99 / R$ 99,99 |
| `aeterna_500mb` | `monthly`, `yearly` | 500 MB | R$ 19,99 / R$ 199,99 |
| `aeterna_1gb` | `monthly`, `yearly` | 1 GB | R$ 29,99 / R$ 299,99 |
| `aeterna_2gb` | `monthly`, `yearly` | 2 GB | R$ 39,99 / R$ 399,99 |
| `aeterna_unlimited` | `monthly`, `yearly` | sem teto comercial | R$ 59,99 / R$ 599,99 |

Configurar Brasil como região disponível e os preços brasileiros aprovados.
Confirmar período de cobrança, renovação automática, descrição, idioma,
política de privacidade, suporte, classificação e informações comerciais do
aplicativo. Ofertas e `offerId` não são necessários no contrato atual; não
criar programa de parceria ou desconto sem etapa própria.

## Developer API e conta de serviço

No projeto Google Cloud associado ao Play Console, habilitar a Google Play
Android Developer API. Criar uma conta de serviço exclusiva para o backend e
conceder no Play Console somente o acesso mínimo necessário para consultar
`purchases.subscriptionsv2.get` e reconhecer assinaturas. Não colocar o JSON no
repositório, no app ou no chat.

Configurar no ambiente das Edge Functions:

- `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` — JSON integral da conta de serviço;
- `M16_RECONCILIATION_SECRET` — segredo do endpoint de reconciliação;
- `GOOGLE_PUBSUB_AUDIENCE` — audiência exata esperada no token OIDC;
- `GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL` — identidade autorizada do push,
  quando usada.

O backend consulta sempre `purchases.subscriptionsv2.get`, valida package,
produto, base plan, estado, `testPurchase` e `obfuscatedAccountId`. O cliente
nunca concede benefício a partir de um objeto local `Purchase`.

## Pub/Sub e RTDN

1. Criar tópico Pub/Sub dedicado ao aplicativo aEterna.
2. Criar subscription push para
   `https://zfpvfljmnlgsqiqdxmka.supabase.co/functions/v1/google-rtdn`.
3. Configurar no Play Console o tópico RTDN exatamente escolhido.
4. Configurar autenticação OIDC do push com a conta de serviço autorizada e a
   audiência exata usada em `GOOGLE_PUBSUB_AUDIENCE`.
5. Garantir que o token recebido seja validado por issuer, audience e, se
   configurado, email da conta de serviço antes de consultar a Developer API.

RTDN é apenas sinal de mudança. O estado final vem da Developer API. O endpoint
deve rejeitar package incorreto, token OIDC inválido, mensagem duplicada e
payload sem mensagem. Mensagens idênticas devem ser idempotentes.

## Testadores e processamento controlado

Adicionar license testers no Play Console, incluindo contas de teste que não
sejam proprietárias da conta de publicação. Instalar um APK/AAB de teste pelo
canal apropriado, com package e assinatura compatíveis com o Play Console.

Executar pending, compra, renovação, cancelamento, grace, account hold, pause,
expiração, reembolso, revoke, restore, troca via `linkedPurchaseToken`,
acknowledgement e RTDN. A resposta `testPurchase` deve ser registrada para
auditoria, mas não concede benefício de produção enquanto
`google_play_control.test_processing_enabled=false`.

Após aprovação e limpeza das fixtures, uma operação controlada pode ativar
somente os dez mapeamentos Google de teste e o flag de processamento de teste.
Produção permanece desligada. A ativação não faz parte desta M.18.0.

## Dependência nativa

M.16 registrou `com.android.billingclient:billing:9.2.1` e o build Android debug
passou. Antes da publicação, conferir no Play Console e na documentação oficial
vigente se a versão continua aceita para submissão, se o target SDK e a política
de billing estão atualizados e se a assinatura do artefato corresponde ao app
Play. Se houver exigência posterior de versão, atualizar em sprint própria e
repetir o contrato Android antes de M.18.9; não substituir silenciosamente a
dependência nesta preparação.

## Responsabilidades

Autônomo após as contas externas estarem prontas: preparar deploy, validar
configuração dos endpoints, executar testes de contrato e conferir flags.

Exige o proprietário: produtos/base plans/preços, Play Console, Cloud API,
conta de serviço, permissões, tópico/subscription Pub/Sub, OIDC, license
testers, instalação do build e ativação controlada.
