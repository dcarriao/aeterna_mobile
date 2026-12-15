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

## R21.12.2 — Integridade dos dados

### Auditoria direcionada

| ID | Pessoa A | Pessoa B | Tipo | A para B | B para A | Inversa | Diagnóstico | Proposta |
|---:|---|---|---|---|---|---:|---|---|
| 480 | Denis | Dionir | FILHO | Filho(a) | Pai | 481 | Inversão de tipo; os papéis explícitos são coerentes | Tipo PAI |
| 481 | Dionir | Denis | PAI | Pai | Filho(a) | 480 | Inversão de tipo na linha inversa | Tipo FILHO |
| 466 | Domair | Douglas | MAE | Mãe | Filho(a) | 467 | Inversão de tipo; papel explícito indica mãe de filho | Tipo FILHO |
| 467 | Douglas | Domair | FILHA | Filho(a) | Mãe | 466 | Inversão de tipo na linha inversa | Tipo MAE |
| 482 | Denis | Domair | FILHA | Filho(a) | Mãe | 483 | Inversão de tipo; papel explícito indica filho de mãe | Tipo MAE |
| 483 | Domair | Denis | MAE | Mãe | Filho(a) | 482 | Inversão de tipo na linha inversa | Tipo FILHO |
| 1056 | Raffaela | Delaine | MAE | Mãe | Filho(a) | 1057 | Relacionamento semanticamente conflitante; não é apenas tipo | Esclarecimento do proprietário |
| 1057 | Delaine | Raffaela | FILHO | Filho(a) | Mãe | 1056 | Inverso do conflito factual de 1056 | Esclarecimento do proprietário |

Não foram encontrados outros registros com o mesmo estado de normalização na
auditoria direcionada. Não foram encontrados pares duplicados além das duas
linhas esperadas de cada relacionamento direto/inverso.

### Origem da gravação inconsistente

O RPC de criação era transacional, mas aceitava `tipo`, `tipo_inverso` e os dois
rótulos livremente. A confirmação de sugestões também podia enviar a
orientação sem uma validação central do par de catálogo. Além disso, a edição,
inativação e exclusão do Mobile executavam operações REST separadas para as
duas direções.

R21.12.2 adiciona `r212_catalog_pair_valido` e os RPCs transacionais de edição,
inativação e exclusão. O Mobile deixou de atualizar ou remover as duas linhas
diretamente pela tabela. O par agora é serializado por advisory lock e a
validação rejeita combinações de tipo/rótulo que não correspondem ao catálogo
oficial em nenhuma das orientações suportadas pelo contrato V2.

### Motor de possibilidades

A normalização continua marcando conflitos em vez de corrigir fatos. O motor
não deve tratar `papel_explicito_prevalece_tipo_inconsistente` como fato
confirmado para corrigir dados. Relações explicitamente conflitantes devem ser
apresentadas como ambíguas ou excluídas da fundamentação até esclarecimento.
Alternativas continuam sendo invalidadas somente no mesmo par confirmado; não
há invalidação global de todos os vínculos entre duas pessoas.

A migration `20261215100000_r2122_filter_invalid_genealogy_evidence.sql` agora
faz `listar_sugestoes_genealogicas` considerar somente parentalidades com
`estado_normalizacao='consistente'`. Conflitos de representação não alimentam
novas hipóteses; conflitos factuais continuam exigindo confirmação humana.

### Correção histórica preparada

`supabase/R2122_MIGRATION_HISTORICA_PREPARADA.sql` contém a proposta
transacional, auditável, idempotente e reversível para os pares 466/467,
480/481 e 482/483. O par 1056/1057 foi deliberadamente excluído da atualização
automática. O arquivo termina com `ROLLBACK` e não foi aplicado.

### Mobile

`MemoriaisScreen` possui categorias visuais distintas: `Memoriais de pessoas`
e `Memoriais de pets`, usando `listarMemorialIdsDePets()` para classificar os
vínculos. O Mapa Familiar Mobile consome o RPC V2 e renderiza nós humanos,
núcleos e pets em seção separada. A integração do contrato V2 está concluída;
a interface genealógica continua sendo a apresentação linear por geração, não
um diagrama visual completo de nós e arestas.

## R21.12.3 — Regularização e completude

### Categorias de regularização

**A — Determináveis após aprovação:** os pares 480/481, 466/467 e 482/483
possuem rótulos explícitos coerentes e somente os tipos persistidos precisam
ser regularizados. Os valores propostos estão na migration preparada, sem
alterar IDs, rótulos ou metadados.

**B — Esclarecimento obrigatório:** 1056/1057 não é uma simples inversão de
tipo. Os registros representam Raffaela como mãe de Delaine. A confirmação do
proprietário é necessária antes de alterar endpoints, papéis ou tipos.

**C — Ausentes e não criados:** as referências de homologação confirmam
Andrey/Raffaela como irmãos, mas esse vínculo não foi criado automaticamente.
Jaqueline possui a relação `CONJUGE` com Douglas (24/25), porém não tinha
vínculo direto com Darlan. Nenhuma relação ausente foi criada.

### Expansão V2

O RPC original incluía Douglas no mapa de Darlan, mas não incluía Jaqueline.
O motivo foi estrutural: a composição adicionava cônjuges dos nós inicialmente
selecionados, mas não cônjuges dos nós derivados durante a expansão. Andrey já
estava no retorno do RPC de Darlan; portanto sua ausência no Web não ocorre no
backend compartilhado.

A migration `20261215110000_r2123_expand_derived_spouses.sql` corrige a
composição para incluir cônjuges dos nós alcançados, mantendo profundidade,
limite, autorização, pets separados e deduplicação. Não foram criadas exceções
por nome ou ID.

Após a correção, em transação revertida:

- Jaqueline passou a aparecer em `pessoas` no mapa de Darlan;
- a aresta de cônjuge Douglas/Jaqueline apareceu em `relacionamentos`;
- nenhum pet apareceu em `pessoas`;
- a relação sintética de cônjuge de um nó derivado foi recuperada uma única
  vez;
- a limpeza sintética foi revertida integralmente.

O consumidor Web não está neste workspace. O commit informado `72bddb8` não
foi resolvido no repositório público `dcarriao/aeterna` via API, portanto não é
possível apontar a linha exata do filtro Web. O contrato backend entregue agora
retorna Andrey e Jaqueline corretamente; o Web deve consumir `pessoas` e
`relacionamentos` sem remover pessoas apenas por `situacao='pendente'`.
