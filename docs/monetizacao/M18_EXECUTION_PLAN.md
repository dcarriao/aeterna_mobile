# M.18.0 — Plano de execução operacional

## Objetivo

Preparar uma única execução integrada de homologação sem repetir os testes
sintéticos M.9–M.16, sem alterar dados reais e sem iniciar M.18.1. O plano
separa ações autônomas de ações do proprietário das contas.

## Ordem única recomendada

1. **Proprietário — contas Apple/Google:** verificar/criar somente produtos
   faltantes, grupo Apple, níveis, base plans, preços BR, metadata, acordos,
   disponibilidade e testadores. Não ativar cobrança.
2. **Proprietário — integrações:** criar API key Apple, conta de serviço Google,
   permissões mínimas, Pub/Sub RTDN, OIDC e URLs. Guardar credenciais somente no
   gerenciador/ambiente de Edge Functions.
3. **Operador autorizado — backend:** configurar secrets sem expô-los, fazer
   deploy das seis funções de billing, executar health checks e confirmar que
   flags e mappings continuam inativos.
4. **Operador — preparação de testes:** criar apenas fixtures sintéticas
   rastreáveis, contas de teste Apple Sandbox/Google license tester e agenda de
   limpeza. Não usar pessoas ou conteúdo reais.
5. **Build owner — mobile:** produzir um build iOS e um Android com a revisão
   atual. Instalar ambos antes dos testes físicos `.etr`, StoreKit 2 e Billing.
   Não publicar.
6. **M18.6 primeiro:** validar export/import/freeze/recovery físico, pois esses
   fluxos exigem build e Storage/worker.
7. **M18.8 depois:** executar Apple Sandbox e Google test purchases, incluindo
   notificações, Developer API, reconciliação e acknowledgement.
8. **M18.3–M18.7:** executar backend, segurança, storage, menores/comunidades e
   exclusão somente em fixtures isoladas. O gate destrutivo continua false.
9. **M18.9:** repetir apenas smoke funcional nos mesmos builds e registrar
   artefatos, versão e logs. Não fazer build por cenário.
10. **M18.10:** revisão final, limpeza, assinatura da matriz e decisão separada
    sobre mappings sandbox/teste. Produção e cobrança real continuam fora desta
    subetapa.

## O que já está aprovado e não deve ser repetido

- M.9/M.10: contratos `.etr`, integridade, criptografia, staging, idempotência,
  reservas, materialização e compensação em fixtures.
- M.11/M.12: estados, avisos, freeze/recovery e capacidade em harness JWT com
  rollback.
- M.13: diagnóstico, reauth, confirmação, cancelamento, idempotência e gate
  destrutivo bloqueado.
- M.14: matriz transacional sintética completa e isolamento sandbox/produção.
- M.15: contratos StoreKit/JWS, migration, mappings e testes de contrato.
- M.16: contratos Google, migration, mappings, `google_play_billing_contract_test`
  e build Android debug.

Somente as lacunas provider-specific, físicas, de Storage API real, deploy,
concurrency multi-device e políticas de conta devem ser executadas.

## Dependências e critérios de parada

- Sem catálogo/credencial/endpoint da loja: parar antes do teste provider-specific.
- Sem deploy e secrets validados: parar antes de enviar compra/notificação.
- Sem build instalado: parar antes de M.18.6, M.18.8 e M.18.9.
- Se qualquer evento inválido conceder benefício: interromper, manter flags
  false, registrar evidência e limpar fixture.
- Se houver resíduo após limpeza: não avançar para outro bloco.
- Se uma operação ameaçar dados reais: cancelar imediatamente; a execução
  destrutiva real não é permitida em M.18.

## Primeira intervenção do proprietário

1. Entrar no App Store Connect do app `6784800243` / bundle
   `br.com.aeternalegado.app`, verificar/criar o grupo
   `aeterna_subscriptions` e os dez IDs Apple com os preços BR aprovados.
2. Criar a API key Apple e disponibilizar seus valores apenas no ambiente
   seguro de Edge Functions; não enviar pelo chat.
3. Entrar no Play Console do package `br.com.aeternalegado.app`, verificar/criar
   os cinco produtos e dez base plans, configurar preços BR e adicionar license
   testers.
4. Criar a conta de serviço mínima, habilitar Developer API, criar Pub/Sub RTDN
   com OIDC e registrar os endpoints já definidos.

Depois dessas ações, o operador autorizado pode configurar secrets e deployar
as funções. Nenhum produto externo, flag, mapping ou cobrança deve ser ativado
como parte da M.18.0.
