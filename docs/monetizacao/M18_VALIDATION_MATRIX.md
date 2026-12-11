# M.18.0 — Matriz de homologação

## Convenções

`PASS-SYNTHETIC` significa que o contrato transacional já foi exercitado com
fixtures e rollback. Não repetir esses testes. `PENDING-PHYSICAL` significa que
a operação ainda precisa de loja, build, Storage/Auth real ou conta de teste.
Fixtures físicas devem usar contas de teste, IDs rastreáveis e limpeza
imediata; nunca usar a conta de produção ou dados reais.

## M.18.1 — Configuração Apple

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| Grupo, 10 produtos, níveis e preços BR | App Store Connect, proprietário | IDs da tabela M18 Apple | Produtos no grupo correto, preços e metadata capturados | Não excluir produto aprovado; corrigir antes de continuar |
| JWS válido, inválido e cadeia incorreta | Sandbox, functions deployadas, root certs | Transações assinadas e payload adulterado | 200 somente para válido; erro sem benefício; logs sem segredo | Remover IDs/eventos de teste |
| bundle, produto e ambiente incorretos | Sandbox | Payload alterado | Rejeição e zero entitlement | Limpar evento |
| Notifications V2 duplicadas/fora de ordem | Sandbox Notifications V2 | UUID repetido e sequência invertida | Idempotência e estado final correto | Limpar notification fixtures |
| appAccountToken entre contas | Dois testadores sandbox | Compra A enviada por B | Rejeição de ownership | Revogar/cancelar teste |
| restore, renewal, cancel, grace, retry, expire, refund | iOS StoreKit 2 físico | Uma assinatura por cenário | Estados M.14 corretos e localized price | Cancelar e aguardar expiração/limpar |
| App Store Server API/reconciliação | Secret e API key configurados | Histórico sandbox | Reconciliação idempotente | Remover registros sintéticos |

## M.18.2 — Configuração Google

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| Cinco produtos, dez base plans e preços BR | Play Console | IDs/base plans M16 | Catálogo e regiões documentados | Não excluir produto publicado; corrigir antes |
| Developer API e acknowledgement | Conta de serviço mínima | purchaseToken de tester | `subscriptionsv2.get` válido e acknowledgement após entitlement | Cancelar compra de teste |
| RTDN OIDC | Cloud Pub/Sub + push | Mensagem válida, token inválido, duplicada | OIDC/audience aceitos só quando corretos; idempotência | Acknowledge/remove mensagens |
| pending/testPurchase sem benefício | License tester, build Play | Compra pending/test | Auditoria criada, benefício não concedido | Cancelar/refundar teste |
| renewal/cancel/grace/hold/pause/expiry/refund/revoke/restore | Android físico | Uma compra por cenário | Estado M.14 final correto | Encerrar assinaturas de teste |
| linkedPurchaseToken e isolamento | Dois testers/contas | Troca de plano e token cruzado | Token antigo revogado só para mesmo dono; cruzado rejeitado | Limpar ambas as contas |

## M.18.3 — Implantação e segurança backend

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| Deploy e secrets | Supabase Functions | Sem transação | Funções respondem sem expor secrets | Remover logs de teste |
| autorização e replay | Functions + JWT/test headers | JWT inválido, segredo errado, evento repetido | 401/403, nenhum benefício, idempotência | Sem linhas persistentes |
| reconciliação concorrente | Ambiente controlado | Dois requests simultâneos | Locks e estado único | Reverter fixture |
| flags | Banco existente | Leitura do controle | Apple/Google/M14/retention/destructive continuam false até aprovação | Não alterar flags |

## M.18.4 — Segurança, comunidades e proteção de menores

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| isolamento de conta/space | JWT fixtures ou contas de teste | Conteúdo próprio, compartilhado e terceiro | Só escopo autorizado retorna | Rollback |
| conteúdo de menor protegido | Fixtures sintéticas autorizadas/não autorizadas | Memória/mídia de menor | Política `minor_content_access_allowed` aplicada | Rollback |
| papéis e convites | Comunidade de teste | owner/member/viewer e convite | Sem escalada de acesso | Excluir comunidade fixture |
| denúncia/bloqueio/moderação | Funcionalidade existente | Conteúdo/comportamento sintético | Denúncia privada, bloqueio e auditoria sem vazamento | Remover casos |

## M.18.5 — Armazenamento, capacidade e preservação

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| byte accounting e limite | Storage de teste | 1 B, 1 MB, limite e concorrência | Soma correta e upload acima do limite rejeitado | Remover objetos e reservas |
| preservação M.6/M.7 | Conta fixture com >50 MB | Cancelamento/renew | Seleção preservada, sem exclusão prematura | Cancelar caso |
| Storage API cleanup | Service role e bucket de teste | Objeto órfão/recuperação | Remoção autorizada e auditada | Confirmar zero objetos |
| capacidade import/recovery | M10/M12 fixtures | arquivo completo/seletivo | Reserva, materialização e rollback corretos | `etr_cancel`/recovery cleanup |

## M.18.6 — Ciclo físico .etr, congelamento e recuperação

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| exportação iOS/Android | Builds instalados, Storage real de teste | Conta fixture, mídia e menor autorizado | `.etr` íntegro, senha, compartilhamento, temporários limpos | Apagar arquivo local e objeto de teste |
| import original/nova conta | Builds + backend deploy | `.etr` acima | Materialização, relações, mídia e idempotência | Cancelar/remover conta fixture |
| freeze físico | Worker deployado, bucket privado | Conta sem atividade sintética | archive `.etr`, verificação e retorno durante freeze | Cancelar freeze/remove archive |
| recovery físico | Worker + password/export | Conta congelada | Recuperação integral/seletiva e arquivo original retido | Remover fixture/archive |
| offline, senha errada e corrupção | Builds | Arquivo inválido/alterado | Rejeição, sem mutação/resíduos | Limpar temporários |

## M.18.7 — Exclusão definitiva e excedente após 90 dias

| Validação | Dependências/ambiente | Fixture | Resultado/evidência | Limpeza |
|---|---|---|---|---|
| diagnóstico/reauth/confirmação/cancel/idempotência | Banco, worker e conta fixture | Conta sintética com referências | Gate, auditoria e cancelamento corretos | Cancelar operação |
| exclusão completa isolada | Nunca conta real; banco/storage/auth fixtures | PostgreSQL, Storage, Auth, billing, comunidade, genealogia, archive | Zero resíduos e referências órfãs; terceiros preservados | Rollback/limpeza administrativa |
| excedente após 90 dias | Política aprovada e scheduler controlado | Arquivo fixture com clock controlado | Apenas excedente elegível removido; legal retention preservado | Desligar scheduler/remover fixture |
| backup/reintrodução | Política do provedor | Fixture excluída | Conta não reaparece em restore operacional | Evidência do provedor; não apagar backup real |

## M.18.8 — Assinaturas e pagamentos de teste

Não repetir a matriz sintética M.14/M.15/M.16: compra, pending, renewal,
cancelamento, expiração, upgrade/downgrade, refund, grace, duplicidade,
out-of-order, restore, token isolation e linked token já passaram em fixtures.

Homologar somente provider-specific: Apple Sandbox StoreKit 2 e Notifications
V2; Google license testers, Developer API, RTDN e acknowledgement. Evidenciar
purchase ID/token, ambiente, conta, logs redigidos, estado M.14 e limpeza.

## M.18.9 — Builds e validação funcional iOS/Android

Primeiro preparar e instalar **um build por plataforma** contendo todas as
alterações necessárias para M.18.6, M.18.8 e telas de billing. Não criar builds
intermediários por teste. A dependência física deve ser resolvida antes dos
testes iOS/Android, nesta ordem: backend deployado, catálogo/configuração,
build assinado, instalação, fixtures, execução da matriz.

Evidências: commit, artefato, assinatura, versão, dispositivo, logs redigidos,
screenshots de fluxo e resultado por cenário. Limpeza: desinstalar/reinstalar
somente quando necessário, remover fixtures e não publicar em produção.

## M.18.10 — Homologação final e liberação comercial

Pré-requisitos: todos os itens físicos acima aprovados, zero resíduos, flags de
produção ainda desligados durante a revisão, termos/suporte/privacidade
aprovados, rollback documentado e proprietário aprovando a mudança.

Evidência final: matriz assinada, relatórios M.9–M.16 preservados, logs de
reconciliação, catálogo Apple/Google, auditoria de secrets, builds e decisão de
ativação. Só depois pode haver operação separada para mappings e cobrança real;
isso não é executado na M.18.0.
