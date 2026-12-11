# Memorial: compartilhamentos e Curador

## Evidência auditada

O compartilhamento histórico do memorial era salvo em `contatos.memorial_id`.
Para o memorial `id=1`, havia quatro contatos legados com esse vínculo:

- Alice, migrada para `pessoas.id=6`;
- Beatriz Sofia Carrião, migrada para `pessoas.id=10`;
- Andrey Carrião, migrado para `pessoas.id=11`;
- Delaine, migrada para `pessoas.id=12`.

O único colaborador moderno existente antes da recuperação era a pessoa `8`,
com papel `leitor`. O proprietário do memorial é a pessoa `5`.

## Recuperação aplicada

A migration `20261211220000_restore_legacy_memorial_shares.sql` materializa
automaticamente os vínculos de `contatos.memorial_id` em
`conteudo_colaboradores`, usando `migracao_pessoas_map` e o proprietário real
de `memoriais`. A operação é idempotente e não duplica concessões existentes.

Após a aplicação, o memorial possui concessões explícitas para as pessoas 6,
8, 10, 11 e 12, todas com papel `leitor` e concedidas pelo proprietário 5.

## Curador e biografia

O histórico de conversa permanece em `memoriais.conversa_curador`. O fluxo
anterior consultava a Edge Function `curator-ai` como proxy genérico e não
possuía ciclo persistente de proposta, aprovação e reversão da biografia.

A migration `20261211221000_memorial_biography_proposals.sql` cria o ciclo
protegido por RLS e RPCs:

- participantes autorizados podem criar propostas;
- somente o proprietário pode aprovar ou rejeitar;
- aprovação atualiza a biografia e guarda a versão anterior na proposta;
- somente a última proposta aprovada pode ser revertida;
- rejeições e reversões preservam o registro histórico.

O app exibe propostas pendentes na aba Biografia do proprietário e permite a
participantes autorizados enviar uma versão enriquecida para revisão. A edição
direta da biografia ficou restrita ao proprietário.

## Pendências

- Validar no dispositivo com uma conta proprietária e uma conta compartilhada.
- Validar que usuário sem autorização não consegue listar, propor ou aprovar.
- Integrar notificações específicas de proposta, se necessário no contrato do
  site e do aplicativo Web.
