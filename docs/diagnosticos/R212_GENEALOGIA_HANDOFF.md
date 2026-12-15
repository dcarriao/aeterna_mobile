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
