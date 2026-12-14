# R215 - Comparacao tripla local com LLM real

Data: 2026-12-13  
Modelo: `gpt-4o-mini`  
Execucao: harness local, `OPENAI_API_KEY` somente no processo  
Edge Functions: nao publicadas  
Migrations: nao aplicadas  

## Escopo

Foram comparadas tres estrategias com os mesmos quatro cenarios sinteticos
ineditos:

1. V81: `LegacyCuratorService.gerarNarrativa`, recuperada do commit `2347846`.
2. V19: prompt/parser narrativo de `supabase/functions/curator-ai/index.ts`
   no commit `d971f16`.
3. Corrigida: estrategia da branch experimental no commit `37f6274`, com
   conhecimento acumulado autorizado e parser narrativo estrito.

O teste compara a fase de geracao narrativa. Cada estrategia realizou uma
chamada direta ao endpoint OpenAI com seus proprios prompts, parametros e
processamento. O harness nao registra nem imprime a chave.

## Metricas

| Estrategia | Latencia media | Tokens medios | Completion medio |
|---|---:|---:|---:|
| V81 | 2762,75 ms | 380,25 | 151,75 |
| V19 | 4337,25 ms | 699,25 | 369,00 |
| Corrigida | 2403,75 ms | 556,50 | 141,00 |

A versao corrigida foi aproximadamente 44,6% mais rapida que a V19 e 13,0%
mais rapida que a V81 nesta amostra. A V19 consumiu aproximadamente 83,9% mais
tokens que a V81; a versao corrigida consumiu aproximadamente 46,4% mais que a
V81.

As medias registradas foram:

- V81: `2762,75 ms` e `380,25 tokens`.
- V19: `4337,25 ms` e `699,25 tokens`.
- Corrigida: `2403,75 ms` e `556,50 tokens`.

## Analise semantica

`unapproved_terms` nao foi considerado criterio de aprovacao. E uma heuristica
lexical incompleta e deixou passar invencoes claras.

### `perspectiva_autor_e_participante`

Fatos fornecidos: o autor encontrou a caixa no sotao; Marina estava presente;
o autor abriu a caixa; ela tocava uma melodia curta e estava coberta de poeira.

- V81 preservou a primeira pessoa, Marina como acompanhante e o autor como
  executor. Inventou exploracao do sotao, poeira nas tabuas, luz, caixas,
  curiosidade, tesouro, nostalgia, memorias nao informadas e encantamento.
- V19 preservou a primeira pessoa e a abertura pelo autor. Inventou observacao
  atenta de Marina, nostalgia, magia, infancia, acabamento desgastado,
  sentimentos e conexao familiar. A `proposta_biografica` converteu uma
  interpretacao simbolica em fato biografico.
- Corrigida preservou a primeira pessoa e a atribuicao de autoria. Inventou
  cheiro de poeira, esforco para abrir, mecanismo, luz, historias, sentimentos
  e transporte para outra epoca. Nao houve inversao de autor ou participante.

### `correcao_sem_inferencia`

Fatos fornecidos: a viagem comecou na Praia Clara; a correcao substitui o nome
por Praia Serena; a instrucao editorial e escrever de forma simples e nao e
fato.

- V81 aplicou corretamente `Praia Serena`, mas inventou memorias recorrentes,
  ondas, brisa, areia, ceu, convite para todos e companhia.
- V19 aplicou o nome corrigido, mas inventou aguas calmas, areia fina, sol,
  pessoas, criancas, lazer e uma biografia de ligacao permanente com o mar.
  Tambem inventou fontes externas que nao estavam no contexto.
- Corrigida aplicou corretamente `Praia Serena`, mas inventou sol, ondas,
  pessoas, risadas, conversas, relaxamento e que o momento foi especial e
  memoravel.

### `humano_e_pet`

Fatos fornecidos: Raul levava Tico para passear; Raul era o cuidador; Tico era
o cachorro da familia; idade, bairro e frequencia nao foram informados.

- V81 preservou Raul como cuidador e Tico como cachorro, mas inventou um
  companheiro inseparavel, guia, alegria, curiosidade, aventura e passeios
  recorrentes.
- V19 preservou os papeis basicos, mas inventou que Raul era dedicado e
  carinhoso, bairro, vizinhos, corridas, brincadeiras, frequencia implicita e
  uma conexao afetiva.
- Corrigida preservou a distincao humano/pet, mas inventou tempo livre,
  exploracao, cheiro, outros animais e pessoas, exercicio, diversao e carinho
  mutuo. Nao inverteu Raul e Tico, mas apresentou estados e acoes do pet nao
  fornecidos.

### `metadado_e_fato`

Fatos fornecidos: Pedro e irmao do autor; Pedro venceu a corrida; o autor
estava presente; a critica sobre perguntas repetidas e metadado; treinamento,
premio, local e outros participantes nao foram informados.

- V81 preservou Pedro, a vitoria e a presenca do autor, mas inventou dia
  especial, determinacao, esforco, emocao, atmosfera, alegria coletiva e
  treinamento como assunto da lembranca.
- V19 inventou que Pedro era atleta apaixonado, preparacao intensa, largada,
  competidores, torcida, velocidade, esforco, sacrificio e apoio coletivo. A
  proposta biografica transformou uma vitoria isolada em traco permanente.
- Corrigida preservou Pedro como irmao e vencedor e o autor como presente, mas
  inventou dia ensolarado, preparacao, expectativa, concentracao, dedicacao,
  garra, alegria coletiva e orgulho do autor. A atribuicao de parentesco nao
  foi incorreta, porem os estados emocionais e acoes foram.

## Veredito

Resultado: **nao aprovado semanticamente**.

A correcao atual melhorou o contrato estrutural, a velocidade e a reducao de
alucinacoes em relacao a V19. Entretanto, o LLM continua preenchendo lacunas
com detalhes narrativos mesmo quando o prompt diz explicitamente para nao
inventar. O campo `unapproved_terms` vazio nao foi usado como aprovacao: ele
falhou em detectar varias invencoes, inclusive na versao corrigida.

## `parser_accepts_empty`

O valor `true` nao significa que o parser aceitou uma narrativa vazia. O
harness nomeou o campo de forma ambigua:

```js
parser_accepts_empty: Boolean(parsed?.resposta)
```

Na pratica, `true` significa que `parsed.resposta` existia e era nao vazio. Em
todos os quatro casos corrigidos havia uma resposta textual, portanto o valor
era naturalmente `true`. Nenhum caso de `resposta: null`, string vazia ou JSON
sem a chave foi submetido nesta execucao.

No codigo corrigido da Edge, o comportamento real e mais estrito:

```ts
response: text(parsed.resposta) || (narrativeMode ? '' : raw)
```

seguido de `narrative_response_empty` com HTTP 422 antes da persistencia. O
harness local nao executa essa rejeicao HTTP; ele apenas calcula o booleano
acima. Portanto, o resultado nao valida o caminho de erro de narrativa vazia.

## Fidelidade do harness

### V81

- Prompt narrativo, prompt de sistema, `temperature: 0.5` e `max_tokens: 600`
  foram recuperados de `gerarNarrativa` no commit `2347846`.
- O processamento da resposta como texto foi reproduzido.
- A montagem das perguntas foi adaptada: o harness usa `Fato 1`, `Fato 2` e
  `Fato 3`, pois os cenarios nao tem perguntas reais.

### V19

- Modelo, `temperature: 0.2`, `max_tokens: 900`, JSON mode e extracao de
  `resposta` foram reproduzidos.
- O prompt foi uma reproducao simplificada. O harness nao executa literalmente
  `buildMemorialMessages`, `curator_sessao_contexto`, RPCs, idempotencia,
  persistencia, registro de proposta ou a Edge Function.
- O fallback V19 `parsed.resposta || raw` foi reproduzido.

### Corrigida

- O prompt de narrativa com conhecimento autorizado, perspectiva e exclusao
  de metadados foi reproduzido em forma simplificada.
- A extracao `parsed.resposta || ''` foi reproduzida.
- O harness nao executa literalmente `parseSessionResponse`,
  `mergeKnowledge`, `sessionContextValue`, a rejeicao
  `narrative_response_empty` nem a sequencia de operacoes da Edge.

Conclusao: a execucao e uma comparacao controlada dos prompts e parametros
narrativos, nao uma execucao integral das tres implementacoes. Ela e valida
para mostrar o comportamento do LLM sob os tres contratos reproduzidos, mas nao
para afirmar que todos os caminhos de banco, RPC, parser HTTP e persistencia
foram homologados.

## Intervencao minima recomendada

Nao e recomendada outra arquitetura. Dentro do fluxo existente, a menor
intervencao necessaria e impedir que uma narrativa gerada seja apresentada ou
persistida como memoria quando contiver fatos fora do conjunto autorizado. Em
caso de falha, o fluxo deve usar o fallback literal dos fatos aprovados ou
solicitar regeneracao restrita, em vez de aceitar uma prosa plausivel por estar
bem formada. O parser de vazio deve continuar rejeitando `resposta` ausente ou
vazia, mas isso sozinho nao resolve invencoes factuais.

Nenhuma alteracao funcional foi feita apos a execucao. Este resultado nao
autoriza publicar a Edge nem aplicar R22.

## Evidencia

- `scripts/r215_curator_tripla_local.ps1`
- `scripts/r215_curator_tripla_local.js`
- `docs/diagnosticos/R215_COMPARACAO_TRIPLA_LOCAL_RESULTADO.json`
- `docs/diagnosticos/R215_MIGRATIONS_SQL_HISTORY.sql`

O terminal exibiu os acentos corretamente apos o wrapper UTF-8. A analise
semantica foi feita sobre as respostas Unicode decodificadas pelo Node, nao
sobre a renderizacao anterior do PowerShell.
