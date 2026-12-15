# R21.12 — Handoff genealógico

## Normalização

O RPC `obter_mapa_familiar_expansao` passou a retornar `version=2` e uma nova
coleção:

```json
{
  "parentalidade_normalizada": [
    {
      "pessoa_parent_id": 101,
      "pessoa_child_id": 102,
      "evidencia_id": 500,
      "tipo_origem": "PAI",
      "natureza_vinculo": "parental",
      "estado_normalizacao": "consistente"
    }
  ]
}
```

`relacionamentos` continua disponível para compatibilidade. A nova coleção é
 a fonte genealógica canônica para geração e núcleos.

O papel explícito em `relacao_a_para_b` prevalece para a normalização quando o
campo `tipo` contradiz os rótulos persistidos. O retorno marca o caso como
`papel_explicito_prevalece_tipo_inconsistente`; nenhum registro é alterado.

Parentalidade e afinidade são separadas:

- `natureza_vinculo=parental`: pai, mãe, filho ou filha;
- `natureza_vinculo=afinidade`: padrasto, madrasta ou enteado.

## Núcleos

Cada item de `nucleos` contém:

```json
{
  "pessoa_id": 101,
  "conjuges": [102],
  "filhos": [103],
  "enteados": [104]
}
```

Filhos são próprios da pessoa que possui o vínculo parental confirmado.
Enteados permanecem no núcleo da pessoa que possui o vínculo de afinidade.
Filhos de cônjuges não são atribuídos automaticamente ao outro cônjuge.

Pets continuam exclusivamente em `pets`.

## Possibilidades

`listar_sugestoes_genealogicas(p_pessoa_referencia_id)` mantém o retorno
existente e agora percorre também relações colaterais confirmadas de tio e
sobrinha. As possibilidades condicionais utilizam `natureza=possivel`,
`fundamentacao`, `evidencias`, `ambiguidades` e `alternativas`.

Para uma pessoa ligada somente a um tio confirmado, o motor pode apresentar,
quando autorizados e fundamentados:

- irmãos do tio como possíveis `PAI` ou `MAE`;
- pais do tio como possíveis `AVO`;
- filhos do tio como possíveis `PRIMO`;
- cônjuge do tio como possível vínculo de afinidade `TIO`.

Nenhuma hipótese é persistida como relação sem confirmação explícita.

## Evidência real somente leitura

O mapa real foi consultado dentro de transação encerrada com `ROLLBACK`.
Resultado observado após o contrato:

- o núcleo parental retornou os quatro filhos existentes, incluindo Denis;
- o núcleo de Darlan separou Beatriz em `filhos` e Jonathas em `enteados`;
- o núcleo de Alice separou Jonathas em `filhos` e Beatriz em `enteados`;
- a consulta de Raffaela retornou 12 possibilidades fundamentadas;
- nenhum relacionamento, sugestão ou permissão real foi persistido pela
  auditoria.

Foram identificadas linhas reais em que `tipo` contradiz os rótulos explícitos
das duas direções. A normalização agora as sinaliza, mas não corrige dados sem
autorização do proprietário.

## Integração

O Web deve usar `parentalidade_normalizada` para construir genealogia e
`nucleos` para renderizar famílias. Não deve inferir parentalidade a partir de
posição visual, conjugalidade ou nomes.

O Mobile mantém o RPC existente no serviço e não cria uma segunda regra de
genealogia. A tela de mapa pode consumir `version=2`, mantendo `relacionamentos`
como fallback compatível.

## R21.12.1 — Semântica e confirmação

### Causa comprovada

As inconsistências tinham duas origens: `tipo` e os rótulos das duas direções
foram persistidos invertidos em algumas linhas, e a geração de possibilidades
não representava a ambiguidade como alternativas selecionáveis. O contrato V2
usa o papel explícito para normalizar a leitura, marca a divergência em
`estado_normalizacao` e não altera o registro original.

### Caso Andrey

A sugestão de Andrey para Raffaela veio da regra
`irmao_do_tio_pode_ser_progenitor`: Andrey é `IRMAO` confirmado de Darlan, e
Darlan aparece como `TIO` de Raffaela. A auditoria também encontrou a relação
histórica em que Raffaela está gravada como `MAE` de Delaine, enquanto Andrey
aparece como filho de Delaine. Essa linha contraditória explica a leitura
inesperada. Nenhum registro real foi corrigido nesta etapa.

### Alternativas e RPCs

Sugestões condicionais retornam `grupo_incompatibilidade`, `condicoes` e
`elegivel_confirmacao`. Para uma mesma candidata, `PAI`, `MAE` e `TIO` são
alternativas. O Mobile permite selecionar uma alternativa por grupo e exibe a
fundamentação e as condições.

- `listar_sugestoes_genealogicas(p_pessoa_referencia_id bigint)` retorna
  `setof public.pessoas_relacionamento_sugestoes`.
- `confirmar_sugestoes_genealogicas(p_sugestao_ids bigint[])` retorna `jsonb`
  com `confirmadas`, `quantidade` e `already_confirmed`.
- `descartar_sugestao_genealogica(p_sugestao_id bigint)` retorna a sugestão
  marcada como `descartada`, com `elegivel_confirmacao=false`.
- `obter_mapa_familiar_expansao(p_pessoa_referencia_id bigint,
  p_direcao text, p_profundidade integer, p_limite integer)` retorna `jsonb`
  com `version=2`, `pessoas`, `relacionamentos`,
  `parentalidade_normalizada`, `nucleos`, `pets` e `expansao`.

Confirmação é transacional e revalida ator, autorização, estado, ciclo,
duplicidade e alternativas antes de criar as duas direções. Seleções
incompatíveis falham sem persistência parcial. Descarte preserva o histórico e
a mesma combinação de evidências não volta a ser gerada. A confirmação
idempotente não duplica relações e invalida alternativas pendentes do mesmo
par.

### Histórico, validação e implantação

As evidências reais 480, 466, 482 e 1056 foram marcadas como
`papel_explicito_prevalece_tipo_inconsistente`. A correção histórica foi
preparada conceitualmente como operação auditada, mas não aplicada porque esta
etapa não modifica registros familiares reais.

A migration `20261214223000_r2121_suggestion_semantics.sql` está registrada no
Supabase remoto. A fixture sintética passou nos dez cenários da R21.12.1,
incluindo atomicidade, seleção individual, descarte persistente e ausência de
permissões de conteúdo. O Mobile agora consome o mapa `version=2` e expõe
alternativas, condições e descarte persistente.

A consulta autenticada real de Raffaela foi executada em transação com
`ROLLBACK` e retornou 11 possibilidades fundamentadas: quatro PAI, três MAE,
um NETO e três TIO. Nenhum relacionamento, sugestão ou permissão real foi
persistido pela consulta.
