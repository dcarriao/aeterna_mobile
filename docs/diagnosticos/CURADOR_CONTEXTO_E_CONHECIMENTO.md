# Curador: contexto e conhecimento autorizado

## Causa comprovada no Memorial de Douglas

O contexto V3 anterior era montado pelo cliente. Mobile e Web enviavam ao LLM
a biografia, memórias/contribuições escolhidas pelo cliente e o histórico da
conversa. A Edge Function apenas fazia autenticação e proxy para a OpenAI; não
recuperava pessoa canônica, relacionamentos familiares ou propostas aprovadas.

No Memorial de Douglas (`memorial_id=1`), a auditoria somente leitura encontrou:

- pessoa canônica `pessoas.id=25`;
- biografia sem os nomes dos pais;
- relacionamento confirmado Douglas→Dionir com `tipo=PAI` e semântica
  `relacao_b_para_a='Pai'`;
- nenhum relacionamento parental confirmado com Domair;
- Domair presente entre pessoas vinculadas, mas sem vínculo de pai registrado;
- conversa persistida contendo a pergunta sobre os pais e a resposta da IA de
  que a biografia não mencionava seus nomes;
- nenhuma ocorrência de “Dionir” ou “Domair” nas conversas e contribuições
  pesquisadas.

Conclusão: o Curador não recebeu a fonte estruturada de relacionamentos. A
resposta sobre a biografia estava coerente com o contexto incompleto recebido,
mas o contexto anterior estava funcionalmente incompleto.

## Camada backend implantada

A migration `20261212090000_curator_authorized_knowledge.sql` implantou:

- `curator_memorial_context(bigint)`;
- `curator_memorial_history_pending(bigint, integer)`;
- `curator_memorial_history_item(bigint, text)`;
- `registrar_curator_history_extraction(bigint, text, text, bigint, text, jsonb, text)`;
- `memorial_curator_history_processing` com chave idempotente por Memorial e
  mensagem de origem.

No Supabase remoto, essa migration está registrada como
`20261212025507_curator_authorized_knowledge`. A Edge Function `curator-ai`
está `ACTIVE` na versão 6, com `verify_jwt=true`.

`curator_memorial_context` exige `pessoa_pode_acessar_memorial`, resolve a
pessoa canônica por Memorial e retorna JSON com Memorial, pessoa, relações,
memórias formalmente associadas, contribuições aprovadas, enriquecimentos
vigentes e conversa histórica. Relações são deduplicadas por par e orientadas
pela pessoa canônica: quando ela é `pessoa_a_id`, usa-se `relacao_b_para_a`; no
lado inverso, usa-se `relacao_a_para_b`. Não há inferência por sobrenome.

Memórias privadas não autorizadas ficam fora. Contribuições entram somente com
`status='aprovado'`. Enriquecimentos entram somente com `status='aprovada'`;
rejeitados e revertidos ficam fora. A conversa é retornada separadamente e não
é tratada isoladamente como prova factual.

## Processamento histórico

`curator_memorial_history_pending` só pode ser executada pelo proprietário e
retorna mensagens humanas ainda não processadas com `source_key` determinístico.
Respostas `assistant` não são selecionadas como evidência.

`curator_memorial_history_item` recupera uma mensagem específica e impede
reprocessamento após registro. `registrar_curator_history_extraction` registra
o resultado e, quando há fato novo, cria proposta pendente com a fonte original.
Não existe aprovação automática de histórico legado.

## Edge Function e contrato

`curator-ai` aceita o modo backend:

```json
{
  "model": "gpt-4o-mini",
  "context_mode": "memorial",
  "memorial_id": 1,
  "question": "Quem são os pais?",
  "response_format": {"type": "json_object"}
}
```

A função busca o contexto pelo RPC autenticado, constrói os `messages` no
backend e remove `context_mode`, `memorial_id`, `question`, `action` e
`source_key` antes de encaminhar à OpenAI. Para histórico, usa
`action='history_extraction'` e persiste a proposta pendente via RPC.

O Mobile passou a usar `context_mode='memorial'`. O Web não foi alterado; deve
migrar seu `answerMemorialTurn` para o contrato backend acima. O contrato
genérico antigo continua aceito para V2, preservando criação de memória,
perguntas e narrativa durante a transição.

## Aprovação e retroalimentação

Após aprovação, o trecho aparece em `enriquecimentos_aprovados` e é recuperado
em novas chamadas. A reversão remove apenas o trecho aplicado e o exclui do
contexto seguinte. Informações de terceiros permanecem pendentes até aprovação
exclusiva do proprietário.

## Evidências executadas

- RPC somente leitura no Douglas retornou Dionir como `Pai` e não retornou
  Domair como pai.
- `curator_memorial_history_pending(1,20)` retornou apenas a pergunta histórica
  do proprietário; não havia afirmação factual persistida sobre Dionir/Domair.
- Fixture isolada com pessoa, pai, Memorial, relação e JWT temporário:
  - contexto real mencionou o pai estruturado;
  - extração histórica real retornou `200` e criou proposta;
  - segunda extração da mesma `source_key` retornou `409`;
  - aprovação retornou `200`;
  - contexto aprovado continha um enriquecimento;
  - reversão retornou `200`;
  - contexto revertido continha zero enriquecimentos.
- Fixture, usuários Auth, pessoas, Memorial, relações, propostas e notificações
  foram removidos ao fim do teste.
- As chamadas usaram JWT temporário legítimo e LLM real; nenhum conteúdo do
  Douglas foi enviado ao LLM durante a fixture administrativa.

## Segurança

- RPCs exigem JWT e autorização do Memorial.
- Processamento histórico exige o proprietário.
- Conteúdo pendente não entra em `enriquecimentos_aprovados`.
- Respostas da IA não são fontes de extração.
- Não há inferência de parentesco.
- Não foram criados índices vetoriais, serviços externos ou credenciais novas.

## Encaminhamento para o Chat Web

O cliente Web deve trocar o envio de contexto montado localmente por:

```ts
supabase.functions.invoke('curator-ai', {
  body: {
    model: 'gpt-4o-mini',
    context_mode: 'memorial',
    memorial_id: memorialId,
    question,
    response_format: { type: 'json_object' },
  },
})
```

Para retroprocessamento, usar `action='history_extraction'` com
`memorial_id` e `source_key` retornada por `curator_memorial_history_pending`.
O Web não deve inserir propostas diretamente nem enviar fatos estruturados como
autoridade.

## Limitações efetivas

- O histórico atual do Douglas não contém a afirmação “Dionir”/“Domair”; a
  camada não inventa esse conteúdo.
- Domair só poderá ser apresentado como pai depois de relacionamento
  confirmado ou proposta aprovada.
- O Web ainda precisa adotar o payload `context_mode='memorial'`; nenhum arquivo
  Web foi modificado.
- A homologação final da resposta do Douglas continua sendo feita pelo
  proprietário no site.
