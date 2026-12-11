# M.3 - Controle efetivo de armazenamento

## Fundação implementada

- Reservas idempotentes por espaço, bucket e caminho.
- Limites em bytes decimais, usando `billing_spaces.capacity_bytes` e consumo existente.
- Reserva concorrente com bloqueio da linha do espaço comercial.
- Confirmação pelo tamanho físico armazenado e liberação em falha/expiração.
- Espaço comercial atribuído ao titular do conteúdo; compartilhamentos não duplicam consumo.
- Espaços ilimitados mantêm `capacity_bytes` nulo.
- Objetos legados sem propriedade confirmada permanecem fora do consumo atribuído.
- Policy de insert do Storage exige reserva válida; upload direto sem reserva é bloqueado.
- Exclusão legítima deve reconciliar/remover o objeto de consumo sem apagar conteúdo automaticamente.

## Integração mobile

`uploadFotoMemoria` e `uploadVideoMemoria` reservam bytes antes do upload, confirmam o tamanho após o armazenamento e liberam a reserva em falha. A consulta autenticada de capacidade está disponível em `StorageQuotaService`.

## Limites

- Plano gratuito: 50.000.000 bytes.
- Plano ilimitado: `capacity_bytes IS NULL`.
- Sem cobrança, compra de planos ou preservação de 90 dias nesta etapa.
- Sem alteração do site ou publicação de build.

Migration: `20261217100000_m3_storage_reservations.sql`.
Rollback: `20261217100000_m3_storage_reservations_rollback.sql`.
