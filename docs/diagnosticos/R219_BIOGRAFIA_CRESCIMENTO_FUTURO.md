# R21.9 — Estratégia futura de crescimento biográfico

Este documento registra a direção técnica para evoluir biografias sem alterar
a Edge `curator-ai` V26, o modelo GPT-5.4 ou os contratos homologados da R21.9.
Não é uma implementação nem autoriza alteração de dados reais.

## Princípios

- A biografia canônica continua sendo uma composição versionada, não um texto
  sobrescrito silenciosamente.
- Cada fato deve manter origem, autor, data, confiança, estado de revisão e a
  pessoa a que se refere.
- Memórias, relações, contribuições e documentos são evidências distintas;
  nenhuma inferência deve virar fato confirmado automaticamente.
- Contradições e duplicidades devem permanecer explícitas para revisão humana.
- O usuário deve poder aceitar, corrigir, rejeitar ou adiar cada sugestão.
- Toda operação de crescimento deve ser idempotente e possuir uma chave de
  operação auditável.

## Fluxo proposto

1. Extrair fatos candidatos de uma memória ou contribuição autorizada.
2. Normalizar pessoa, período, local, evento e tipo de evidência.
3. Deduplicar por identidade canônica, fonte e chave de operação.
4. Classificar confiança e registrar contradições sem apagar versões anteriores.
5. Apresentar uma proposta incremental ao usuário responsável.
6. Aplicar somente os fatos aprovados, mantendo histórico e proveniência.
7. Recalcular o resumo biográfico por versão, sem alterar a evidência original.

## Contrato futuro mínimo

Uma futura API deverá receber `pessoa_id`, `fonte_tipo`, `fonte_id`,
`idempotency_key` e `modo` (`propor` ou `aplicar`). A resposta deverá conter
`operacao_id`, `versao_base`, `fatos_propostos`, `lacunas`, `duplicidades`,
`contradicoes`, `proveniencia` e `estado`.

Nenhum desses campos deve ser inferido no cliente a partir de texto livre. O
servidor deve revalidar autorização, identidade canônica e versão base antes de
aplicar uma proposta.

## Fora do escopo da R21.9

- Alterar a Edge V26 ou o prompt GPT-5.4.
- Criar tabelas ou RPCs de produção para crescimento biográfico.
- Executar backfill de biografias existentes.
- Automatizar publicação sem aprovação explícita.
