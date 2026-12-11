# 13 — Plano de sprints futuras

Numeração alinhada ao pedido do Darlan (ajustável). **Nenhuma destas sprints foi iniciada.**  
Cada item lista: objetivo, dependências, tabelas/arquivos impactados (estimativa), riscos, testes, migration?, impacto site+mobile.

---

### M.1 — Modelo de dados dos planos e espaços
- **Objetivo:** Tabelas/conceitos de espaço, membros, planos, estados (sem billing store).  
- **Deps:** M.0; decisão titular=`pessoas.id`.  
- **Tabelas:** novas `billing_*` (ou evolução de `planos`); **não** misturar com `pessoas.situacao`.  
- **Arquivos:** docs → depois models Dart + site.  
- **Riscos:** confundir convite familiar com membro de espaço.  
- **Testes:** constraints max 10; free não compartilha.  
- **Migration:** Sim (futura).  
- **Site+mobile:** Ambos leem o mesmo modelo.

### M.2 — Medição confiável do Storage
- **Objetivo:** `byte_size` + path + reconciliação; soma por espaço.  
- **Deps:** M.1; inventário buckets console; auditoria site uploads.  
- **Tabelas:** assets / colunas tamanho.  
- **Arquivos:** todos upload points (06_).  
- **Riscos:** órfãos; paths legados; site divergente.  
- **Testes:** upload 1B/1MB; delete; reconciliação.  
- **Migration:** Sim.  
- **Site+mobile:** Obrigatório paridade de gravação de tamanho.

### M.3 — Limites e bloqueio de upload
- **Objetivo:** Recusar ops que aumentam bytes no `at_limit`.  
- **Deps:** M.2; caminho server-side (senão inseguro — 11_).  
- **Arquivos:** upload*; UX erros.  
- **Riscos:** bypass anon; race dois uploads.  
- **Testes:** at_limit; delete libera; texto ainda edita.  
- **Migration:** Policies/RPC.  
- **Site+mobile:** Ambos.

### M.4 — Compartilhamento do espaço
- **Status:** concluída no backend; migrations e validação sintética publicadas.
- **Objetivo:** Convidar até 9 membros; pool único.  
- **Deps:** M.1.  
- **Riscos:** misturar com `convites_familiares`.  
- **Testes:** 11º membro rejeitado; free bloqueado.  
- **Migration:** Sim.  
- **Site+mobile:** Ambos.

### M.5 — Interface de consumo
- **Status:** concluída no mobile; catálogo, consumo, convites e espaço publicados.
- **Objetivo:** Mostrar usado/limite/membros (substituir stub perfil).  
- **Deps:** M.2.  
- **Arquivos:** `perfil_screen.dart` + site.  
- **Migration:** Não necessariamente.  
- **Site+mobile:** Ambos.

### M.6 — Modo de Preservação
- **Status:** concluída no backend e mobile; seleção de conteúdo permanece reservada à M.7.
- **Objetivo:** Estados e regras quando pago → free com >50 MB.  
- **Deps:** M.1–M.3.  
- **Riscos:** user pensa que perdeu dados.  
- **Testes:** cancelamento não apaga; renew restaura.  
- **Migration:** Sim (flags).  
- **Site+mobile:** Ambos.

### M.7 — Seleção dos 50 MB visíveis
- **Status:** concluída com seleção transacional e exclusão de produção desabilitada até a exportação `.etr` da M.9.
- **Objetivo:** UI de escolha explícita; nenhuma seleção automática é aplicada nesta etapa.
- **Deps:** M.6.  
- **Testes:** determinismo da ordenação.  
- **Migration:** flags seleção.  
- **Site+mobile:** Ambos.

### M.8 — Arquitetura do formato `.etr`
- **Status:** concluída; especificação, schemas, leitor/escritor ZIP64, integridade e criptografia autenticada publicados.
- **Objetivo:** Spec entidades, remapeamento, o que não vai.  
- **Deps:** inventários 01–05; **não** crypto final se ainda aberto.  
- **Migration:** Não.  
- **Site+mobile:** Spec compartilhada.

### M.9 — Exportação `.etr`
- **Status:** concluída para exportação autorizada; contratos backend, estimativa, exportação mobile, integridade, criptografia e auditoria consolidados. Importação, congelamento e exclusão permanecem desabilitados.
- **Objetivo:** Gerar/baixar arquivo.  
- **Deps:** M.8; M.2 (lista arquivos).  
- **Riscos:** dados de terceiros; tamanho.  
- **Migration:** Possível job.  
- **Site+mobile:** Ambos ou um gera e o outro consome.

### M.10 — Importação `.etr`
- **Status:** contratos backend, staging, idempotência, reservas M.3, materialização transacional, recuperação de falhas e fluxo Flutter implementados; validação operacional sintética autenticada concluída. Validação física iOS/Android e Storage API permanece obrigatória na M.18. M.11 não iniciada.
- **Objetivo:** Restaurar em conta nova/freeze.  
- **Deps:** M.9.  
- **Riscos:** ID collision; quota.  
- **Migration:** RPC import.  
- **Site+mobile:** Ambos.

### M.11 — Freeze de contas inativas
- **Status:** controle server-side de acesso efetivo, elegibilidade, avisos, arquivamento privado `.etr` e estados de congelamento implementados; remoção, expiração e congelamento automático permanecem desabilitados. Validação física integral permanece na M.18. M.12 não iniciada.
- **Objetivo:** Job >1 ano → `.etr` → purge → `freeze`.  
- **Deps:** M.8–M.9; atividade (08_ / feature activity).  
- **Riscos:** falso positivo sessão persistente.  
- **Migration:** status + job.  
- **Site+mobile:** Login ambos respeitam freeze.

### M.12 — Recuperação de conta congelada
- **Status:** resumo autenticado, recuperação seletiva/integral, reservas M.3, idempotência, materialização M.10 e preservação do arquivo original implementados; validação física integral permanece na M.18. M.13 não iniciada.
- **Deps:** M.10–M.11.  
- **Testes:** login freeze → restore.  

### M.13 — Exclusão definitiva
- **Status:** finalizada como implementação contratual: diagnóstico, reautenticação, confirmação explícita, idempotência, cancelamento, exportação opcional, auditoria e worker protegido implementados. Execução destrutiva real, exclusão automática do excedente, congelamento automático e expiração de arquivos congelados permanecem desabilitados. Validação física integral está pendente na M.18.
- **Objetivo:** Pedido explícito + oferta `.etr` + purge seguro.  
- **Deps:** M.9; mapa refs terceiros (09_).  
- **Riscos:** apagar conteúdo alheio; Storage órfão.  
- **Site+mobile:** Ambos + LGPD.

### M.14 — Backend de cobrança
- **Status:** backend unificado independente de provedor implementado com mapeamento de produtos, eventos financeiros idempotentes, transações, reconciliação, estados de benefícios, isolamento sandbox/produção e contratos para Apple, Google, web e fixtures. Cobrança real, produtos de loja, contratação na UI e reconciliação automática permanecem desabilitados.
- **Objetivo:** Entitlements, recibos, webhook → `billing_state`.  
- **Deps:** M.1.  
- **Riscos:** secrets; replay.  
- **Site+mobile:** source of truth server.

### M.15 — Apple StoreKit
- **Status:** implementação Apple StoreKit 2, vínculo `appAccountToken`, verificador JWS server-side, Notifications V2 idempotentes, App Store Server API, reconciliação protegida, mapeamentos inativos e interface iOS concluídos. Produtos, grupo, credenciais Apple, URLs de notificação, deploy das funções e validação física sandbox permanecem pendentes externamente; cobrança e benefícios continuam desabilitados.
- **Deps:** M.14.
- **Impacto:** iOS only + server validate.

### M.16 — Google Play Billing
- **Status:** implementação Android Billing Library 9.2.1, `obfuscatedAccountId`, validação server-side via `purchases.subscriptionsv2.get`, acknowledgement protegido, RTDN Pub/Sub idempotente, reconciliação, mapeamentos inativos e interface Android concluídos. Produtos, base plans, permissões Google, Pub/Sub, segredos, deploy das funções e validação física permanecem pendentes externamente; cobrança e benefícios continuam desabilitados.
- **Deps:** M.14.
- **Impacto:** Android + server.

### M.17 — Compatibilidade com o site
- **Objetivo:** Fechar gaps da auditoria site; paridade limites/preservação.  
- **Deps:** repo site disponível; M.1–M.7 mínimos.  

### M.18 — Testes integrados
- **Status:** M.18.0 — Preparação operacional concluída em documentação. Foram consolidados os procedimentos específicos Apple/Google, implantação backend e matriz de homologação, sem criar produtos, alterar dados, configurar credenciais, publicar builds ou ativar cobrança. M.18.1–M.18.10 permanecem não iniciadas.
- **Objetivo:** Matriz mobile+site+Storage+billing sandbox.
- **Obrigatório para validar fisicamente a M.9:** geração do `.etr` em iOS e Android, compartilhamento nativo, recebimento do arquivo, limpeza de temporários, senha incorreta, integridade e comportamento sem conectividade.
- **Obrigatório para validar fisicamente a M.10:** importação em conta original e nova, seleção, reservas, mídias, idempotência, falha parcial, recuperação, cancelamento e ausência de resíduos.
- **Obrigatório para validar fisicamente a M.11:** acesso efetivo mobile/site, avisos 335/350/358, arquivamento privado `.etr` backend, chave gerenciada, verificação, retorno durante processamento, revalidação comercial, recuperação e ausência de remoção ou resíduos.
- **Obrigatório para validar fisicamente a M.12:** descriptografia backend, recuperação integral/seletiva, upload de mídias com reservas, exportação protegida por senha, retomada, preservação do arquivo e ciclo iOS/Android.
- **Obrigatório para validar fisicamente a M.13:** executar fixtures sintéticas isoladas e removíveis cobrindo diagnóstico, reautenticação, confirmação, cancelamento, idempotência e exportação opcional; exclusão efetiva em PostgreSQL; objetos no Storage; identidade Auth; billing, espaços e entitlements; comunidades; referências genealógicas; conteúdos compartilhados de terceiros; arquivos congelados; resíduos e referências órfãs; retry seguro; e evidência de que a exclusão destrutiva de contas reais permanece bloqueada antes do gate.
- **Obrigatório para validar operacionalmente a M.14:** fixtures de compra confirmada, pendência, renovação, cancelamento sem perda antecipada, expiração, upgrade, downgrade, reembolso, tolerância, duplicidade, ordem invertida, restauração, concorrência, reconciliação, isolamento, sandbox/produção, espaços compartilhados, preservação M.6/M.7 e ausência de resíduos sintéticos; depois, validação provider-specific em sandbox sem ativar cobrança real.
- **Obrigatório para validar operacionalmente a M.15:** produtos e grupo no App Store Connect, JWS válido/inválido, bundle/produto/ambiente incorretos, notificações V2 duplicadas e fora de ordem, vínculo `appAccountToken` entre contas, restauração, renovação, cancelamento sem perda antecipada, grace, billing retry, expiração, reembolso, reconciliação App Store Server API, preços localizados e ciclo StoreKit 2 no iOS; sandbox e produção devem permanecer isolados.
- **Obrigatório para validar operacionalmente a M.16:** produtos/base plans no Play Console, `purchaseToken` válido/inválido, package/product/base plan incorretos, `obfuscatedAccountId` entre contas, tokens duplicados e `linkedPurchaseToken`, pending, renewal, cancellation, grace, account hold, pause, expiry, refund, revoke, acknowledgement idempotente, RTDN autenticado, reconciliação `subscriptionsv2.get`, test purchase sem benefício de produção, preços localizados e ciclo Android.

#### M.18.0 — Preparação operacional

- Entregáveis: `docs/monetizacao/M18_APPLE_SETUP.md`, `M18_GOOGLE_SETUP.md`,
  `M18_BACKEND_DEPLOYMENT.md`, `M18_VALIDATION_MATRIX.md` e
  `M18_EXECUTION_PLAN.md`.
- Apple: grupo `aeterna_subscriptions`, dez produtos, cinco níveis, preços
  brasileiros, API key, certificados raiz JWS, Notifications V2, Sandbox e
  mappings controlados.
- Google: cinco produtos, dez base plans, preços brasileiros, Developer API,
  conta de serviço, Pub/Sub/OIDC, license testers e processamento de teste
  controlado.
- Backend: seis funções de billing pendentes de deploy, secrets pendentes de
  configuração e migrations M.15/M.16 já aplicadas. Nenhuma migration nova ou
  flag foi executada nesta subetapa.
- Dependência crítica: instalar um único build iOS e um único build Android
  antes dos testes físicos `.etr`, StoreKit 2, Billing e validações funcionais,
  evitando builds repetitivos.
- Primeira ação externa: proprietário configura e verifica os catálogos Apple e
  Google, API key/conta de serviço, Pub/Sub/OIDC e testadores; somente depois o
  operador autorizado configura secrets e deploya as funções.
- Referência operacional: `docs/monetizacao/M18_EXECUTION_PLAN.md`.

### M.19 — Preparação para publicação
- **Objetivo:** Produtos loja, privacidade, suporte, feature flags, rollback.

## Metodologia permanente de homologacao

- Toda alteracao funcional, visual ou comportamental deve gerar uma nova versao
  de teste para iOS e Android antes de iniciar outra alteracao.
- A proxima alteracao somente inicia depois da homologacao funcional da versao
  anterior pelo proprietario.
- Alteracoes exclusivamente documentais nao exigem build.
- `1.0.0+81` permanece como referencia historica da ultima versao homologada
  pessoalmente; nao fazer rollback indiscriminado para essa versao.
- A correcao de midias historicas fica pendente de homologacao autenticada web
  antes de gerar novas versoes mobile; pagamentos, M.18 e rotinas destrutivas
  permanecem suspensos.

### M.2.1.A.2 — Identidade civil, CPF e arquitetura de confiança
- **Objetivo:** CPF protegido por conta, estados de verificação, comunidades
  privadas, proteção de menores e auditoria server-side.
- **Deps:** M.2.1.A; parecer jurídico LGPD; contrato de identidade Auth.
- **Riscos:** coleta obrigatória sem base legal; correlação indevida; fraude;
  impacto em contas legadas e no site compartilhado.
- **Migration:** Somente após desenho aprovado; não nesta etapa documental.
- **Site+mobile:** Contrato compartilhado obrigatório antes de enforcement.

### M.2.8 — Denúncias, bloqueios e moderação
- **Objetivo:** Denunciar conteúdo/comportamento, bloquear, moderar, suspender,
  investigar e contestar decisões em comunidades privadas.
- **Deps:** M.2.1.A.2; identidade Auth; auditoria server-side.
- **Riscos:** abuso de moderacao, falso positivo, vazamento de denuncia.
- **Migration:** Possivel ledger e estados de moderacao.

### M.2.9 — Proteção de menores e segurança comunitária
- **Objetivo:** Privacidade por padrao, responsaveis legais, consentimento,
  destinatarios explicitos, resposta a abuso e preservacao legal restrita.
- **Deps:** M.2.1.A.2; M.2.8; parecer juridico especifico.
- **Riscos:** exposicao de menores, redistribuicao, retencao inadequada.
- **Migration:** Possivel politica de protecao e auditoria.

## Programa Parceiros aEterna

Bloco aprovado para o roadmap futuro. Nenhuma etapa foi implementada nesta
sprint; percentuais, descontos, niveis, base de calculo e assinaturas anuais
serao definidos em M.20.

### M.20 — Arquitetura e regras comerciais do programa
Definir regras, percentuais, descontos, niveis, base de calculo, carencia e
tratamento de assinaturas anuais.

### M.21 — Cadastro de parceiros e cupons personalizados
Cadastro gratuito, botao "Seja nosso parceiro" e cupons personalizados.

### M.22 — Links de indicacao e atribuicao de assinaturas
Links rastreaveis e atribuicao segura de novos assinantes indicados.

### M.23 — Integracao de descontos com Apple e Google
Integrar desconto com os fluxos de StoreKit e Google Play sem autoridade no
cliente.

### M.24 — Motor de comissoes recorrentes e progressivas
Calcular comissoes recorrentes sobre assinaturas pagas elegiveis e permitir
remuneracao progressiva conforme regras aprovadas.

### M.25 — Carencia, estornos e prevencao de fraudes
Aplicar bonus apos a terceira mensalidade efetivamente paga e tratar estornos,
duplicidades, autoindicacao e fraude.

### M.26 — Interface mobile e painel do parceiro
Expor cadastro, links, cupons, saldo e status por interface autorizada.

### M.27 — Pagamentos via Pix e conciliacao financeira
Liquidar pagamentos via Pix e conciliar financeiramente com trilha auditavel.

### M.28 — Termos de participacao e obrigacoes fiscais
Definir aceite, responsabilidades, documentos e obrigacoes fiscais.

### M.29 — Testes integrados e lancamento
Testar atribuicao, descontos, comissoes, carencia, estornos, Pix e lancamento.

### Premissas aprovadas

- Cadastro gratuito e botao "Seja nosso parceiro".
- Cupons personalizados e links de indicacao.
- Desconto para novos assinantes indicados.
- Bonus correspondente a receita do primeiro mes, liberado apos a terceira
  mensalidade efetivamente paga.
- Comissoes recorrentes sobre assinaturas pagas elegiveis.
- Possibilidade de remuneracao progressiva.
- Pagamentos via Pix.
- Proibicao de autoindicacao, duplicidade de comissoes e remuneracao por
  recrutamento de parceiros.

O programa deve ser considerado nas decisoes arquiteturais de M.14, M.15 e
M.16, especialmente em atribuicao, webhooks, idempotencia, estornos e
conciliacao. Nao implementar agora.

## Protecao futura de midias

### M.30 — Protecao contra captura e gravacao de tela
Mitigacoes especificas para iOS e Android, sem prometer bloqueio absoluto.

### M.31 — Protecao contra copia e download nao autorizado
URLs temporarias, acesso autenticado, revogacao e controles de exportacao.

### M.32 — Marcas d'agua e rastreabilidade avancada de midias
Marcas individualizadas, ledger de acesso e investigacao de redistribuicao.

M.30-M.32 devem preservar exportacao das proprias memorias e a futura
portabilidade `.etr`; nao substituem moderacao, consentimento ou controle de
acesso.

---

## Ordem recomendada (crítica)

`M.1 → M.2 → (segurança RLS paralela) → M.3 → M.4 → M.5 → M.6 → M.7`, depois trilho `.etr`/Freeze/exclusão (`M.8+`), depois lojas (`M.14–16`), site (`M.17`), testes/pub (`M.18–19`).

**Próxima única a iniciar após a preparação M.18.0:** **M.18.1**, somente após
as configurações externas Apple e os pré-requisitos de backend definidos nos
documentos M18 estarem concluídos. M.18.1 não foi iniciada nesta subetapa.
