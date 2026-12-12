# Recuperação histórica e integridade funcional

## Estado da entrega

Referencia inicial: commit `1165a33`.

Commit desta etapa: o commit que contém este relatório e os guardrails abaixo.

Versão Mobile preservada: `1.0.0+82`.

Restrições respeitadas:

- nenhum arquivo em `D:\aeterna` foi modificado;
- nenhuma build foi gerada;
- pagamentos e monetização continuam suspensos;
- nenhum bucket foi tornado público;
- nenhuma credencial foi adicionada ao repositório;
- nenhuma migration destrutiva foi aplicada;
- nenhuma recuperação de registros reais foi aplicada no banco operacional;
- nenhuma nova chamada ao LLM com dados privados reais foi feita nesta etapa.

## Preservação e backups

### Backup histórico

Backup utilizado somente para leitura isolada:

```text
D:\aeterna_backups\postgres-m2.1c-20261209-132000\aeterna.dump.enc
D:\aeterna_backups\postgres-m2.1c-20261209-132000\aeterna.dump
```

Metadados do backup:

- criado em `2026-12-09T17:05:34.8664109Z`;
- formato `pg_dump custom`;
- 897.985 bytes criptografados;
- SHA-256 criptografado:
  `735446C95D40749ED34F9EED63C4D2BB46D4A95FABAD74124E176CEF5AFDA833`.

As ferramentas oficiais PostgreSQL 17.12 foram obtidas em ambiente temporário.
`pg_restore -l` e extrações seletivas foram executados sem restaurar o dump em
qualquer banco.

### Backup atualizado

Não foi possível criar um novo `pg_dump` remoto nesta etapa. O script seguro do
projeto exige `AETERNA_DATABASE_URL`; essa variável não está disponível no
ambiente. O `supabase db dump --remote` também não pôde executar porque Docker
ou Podman não estão instalados.

O backup histórico foi preservado e não foi sobrescrito. A criação do backup
atual continua pendente de uma URL PostgreSQL ou ambiente oficial com Docker,
sem registrar credenciais no Git.

## Recuperação histórica do Douglas

### Comparação comprovada

Memorial: `memoriais.id=1`.

Estado operacional antes desta etapa:

- 5 mensagens em `conversa_curador`;
- 2 mensagens `user`;
- 3 mensagens `assistant`.

Estado do backup de 09/12:

- 35 mensagens;
- 17 mensagens `user`;
- 18 mensagens `assistant`.

Comparação por hash de conteúdo:

- 1 das 5 mensagens atuais coincide com a ordem 18 do backup;
- as outras 4 mensagens atuais não coincidem com os 35 itens do backup;
- a biografia atual e a do backup têm o mesmo tamanho e MD5.

Conclusão: há 30 mensagens históricas comprovadamente presentes no backup e
ausentes do snapshot operacional atual. A operação que produziu a divergência
continua não atribuída. Não se deve misturar automaticamente as 30 mensagens
com as 5 atuais porque quatro itens atuais podem ser posteriores ao backup.

### Plano seletivo não aplicado

O plano seguro é:

1. Preservar cópia imutável do dump e verificar o SHA-256.
2. Restaurar somente em PostgreSQL isolado.
3. Extrair o registro do Memorial 1 e calcular hashes por ordem, papel e
   conteúdo.
4. Comparar com o registro operacional atual.
5. Classificar cada item como antigo ausente, atual, duplicado ou posterior ao
   backup.
6. Submeter uma proposta de merge sem remover as 5 mensagens atuais.
7. Aplicar somente após autorização específica.

Nenhuma mensagem foi reinserida. Nenhuma permissão, autoria, data ou associação
foi inventada. LLM não foi usado para reconstrução.

## Tentativa de execução autorizada

Foi criada e aplicada a migration remota
`20261212143012_curator_history_recovery_merge`, disponibilizando a função
transacional `mesclar_historico_curador_memorial(bigint, jsonb)`. A função usa
lock na linha do Memorial, preserva mensagens atuais, deduplica por papel e
conteúdo e é idempotente.

A execução do payload histórico foi interrompida antes do merge porque a
transferência manual do JSON codificado apresentou corrupção de transporte. O
banco rejeitou o payload antes da atualização. O staging temporário foi
removido e a verificação posterior confirmou:

- mensagens atuais: 5;
- MD5 atual do JSON: `1e7df700d674b35f1677787949023cbd`;
- staging residual: removido;
- mensagens históricas aplicadas: 0.

Portanto, a recuperação autorizada ainda não está concluída. Nenhuma mensagem
foi alterada, duplicada ou eliminada durante a tentativa. O próximo passo
seguro é executar a mesma função através de um cliente PostgreSQL/serviço
interno que consiga transportar o dump sem reserialização manual.

## Caso Mimi

Memorial: `memoriais.id=2`.

Pessoa canônica: `pessoas.id=20`, tipo `pet`, falecido.

Memórias encontradas no banco atual e no backup histórico:

| Memória | ID | Data | Fotos | Vídeos | Memorial ID | Participantes |
|---|---:|---|---:|---:|---:|---|
| Eu e a Mimi | 37 | 15/03/2020 | 3 | 0 | nulo | Mimi como participante e compartilhada |
| Mimi na cama | 38 | 20/03/2020 | 4 | 0 | nulo | nenhum registro |

O Memorial 2 está vinculado formalmente à pessoa 20, mas as duas memórias não
possuem `memorial_id=2`. A memória 37 possui participação formal de Mimi; a 38
não possui participação. Portanto, o zero exibido no Memorial é compatível com
o contrato atual de recuperação por associação formal, e não prova perda das
memórias ou fotos.

Não foram alteradas associações. A disponibilização ao Memorial exige ação
explícita autorizada do proprietário, sem associação automática por título,
texto ou fotografia.

## Fixture residual removida

Foi localizada uma fixture comprovada criada para testes:

- pessoa 512, `Fixture Owner Context`;
- e-mail `.invalid` de fixture;
- auth UUID temporário;
- Memorial 12, `Fixture Memorial`;
- nenhum conteúdo, permissão, proposta ou sessão dependente.

Após a evidência somente leitura, a fixture e seus dois eventos de identidade
temporários foram removidos. A verificação posterior confirmou:

- pessoa fixture: 0;
- Memorial fixture: 0;
- mensagens de Douglas: 5;
- memórias Mimi 37/38: 2.

Nenhum registro real foi incluído nessa limpeza.

## Correções estruturais aplicadas

### Histórico do Curador

Migration remota:

```text
20261212043537_integrity_guardrails
```

Foi criado o trigger `proteger_historico_curador_memorial` em
`memoriais`, que rejeita um `UPDATE` de `conversa_curador` quando algum item do
array anterior não aparece no novo array.

Isso transforma uma sobrescrita silenciosa em erro explícito. O trigger não
apaga, mescla ou restaura mensagens.

### Participantes e compartilhamentos

Foi criada a RPC:

```text
substituir_permissoes_memoria(
  p_memoria_id bigint,
  p_pessoa_ids bigint[],
  p_papel text
) returns jsonb
```

Regras:

- papéis permitidos: `participante` e `compartilhado`;
- exige proprietário em `memorias.usuario_id`;
- valida as pessoas informadas;
- substitui somente o papel solicitado;
- preserva o outro papel;
- executa a substituição em uma única transação;
- não concede acesso por participação;
- não permite execução por `anon`.

O Mobile passou a utilizar essa RPC e deixou de executar `DELETE` seguido de

### Edição e remoção de memórias

O Mobile passou a exigir `memorias.usuario_id = PessoaRepository.usuarioId` e
confirmar uma linha retornada ao:

- editar título, conteúdo e categoria;
- alterar visibilidade;
- salvar data do evento;
- remover mídias;
- excluir memória;
- fazer upload de foto ou vídeo para uma memória.

Uma resposta sem linha afetada agora é erro de autorização ou inexistência,
não sucesso silencioso.

### Leitura de permissões

Falhas ao consultar `conteudo_permissoes` não retornam mais `{}` como se a
memória não tivesse participantes. A falha é propagada para impedir que uma
coleção vazia seja interpretada como solicitação de remoção.

## Contratos preservados

### Curador contextual

A Edge Function permanece na versão 6, `ACTIVE`, com `verify_jwt=true`. O
contrato continua:

```json
{
  "model": "gpt-4o-mini",
  "context_mode": "memorial",
  "memorial_id": 1,
  "question": "...",
  "response_format": {"type": "json_object"}
}
```

O backend recupera pessoa canônica, biografia, relações, memórias autorizadas,
contribuições aprovadas, enriquecimentos aprovados e histórico autorizado.

### Processamento histórico

Permanecem disponíveis:

- `curator_memorial_context(bigint)`;
- `curator_memorial_history_pending(bigint, integer)`;
- `curator_memorial_history_item(bigint, text)`;
- `registrar_curator_history_extraction(bigint, text, text, bigint, text,
  jsonb, text)`.

Nenhum processamento histórico real foi executado nesta etapa.

### Participantes

Contrato atual:

```text
conteudo_permissoes
tipo_conteudo = 'memoria'
papel = 'participante' | 'compartilhado'
pessoa_id = pessoas.id
```

Participação e acesso permanecem independentes. Pets podem participar, mas não
são contas autenticadas.

### Relacionamentos

O catálogo remoto continua em `tipos_relacionamento`, com 28 tipos ativos. A
tabela operacional é `pessoas_relacionamentos`, usando IDs de `pessoas`; cada
relação criada pelo Mobile mantém linhas direta e inversa.

## Biografia evolutiva

O campo apresentado pelo Mobile e Web continua sendo `memoriais.biografia`.
Propostas e revisões ficam em `memorial_biography_proposals` e
`memorial_biography_proposal_revisions`.

Para Douglas, o estado atual permanece:

- 0 propostas;
- 0 revisões;
- 0 processamentos históricos;
- nenhuma biografia enriquecida aprovada.

A aprovação de uma proposta já atualiza a biografia vigente e registra a
biografia anterior; a reversão remove o trecho aplicado e registra a revisão.
O ciclo não foi executado para Douglas e nenhuma alteração automática foi feita
em sua biografia.

Não foi implementada nesta etapa uma nova geração narrativa por LLM. Isso exige
aprovação funcional específica e deve preservar original, fontes, autoria e
versões anteriores.

## Validações executadas

### Banco

- Trigger de proteção criado e confirmado por metadados remotos.
- RPC de permissões criada e confirmada por assinatura remota.
- Contagens reais preservadas após a limpeza da fixture.
- Backup antigo extraído seletivamente em ambiente isolado.
- 35 mensagens do Douglas confirmadas no backup.
- Memórias 37/38 e mídias confirmadas no backup e no banco atual.

Não foram executadas operações de teste de escrita contra dados reais.

### Mobile

```text
flutter test --no-pub
26 testes passaram.
```

```text
flutter analyze --no-pub
0 erros.
315 issues informativos/avisos preexistentes ou não bloqueantes.
```

Nenhuma build foi gerada.

### LLM

Nenhuma nova chamada real ao LLM usando dados privados do Douglas foi feita
nesta etapa. As chamadas reais da fixture anterior continuam documentadas em
`CURADOR_CONTEXTO_E_CONHECIMENTO.md`.

## Pendências e riscos

1. Criar backup PostgreSQL atualizado quando houver conexão oficial disponível.
2. Obter aprovação do plano de merge das 30 mensagens reais.
3. Executar recuperação seletiva em ambiente isolado e comparar novamente antes
   de qualquer escrita operacional.
4. Migrar o histórico legado para mensagens append-only somente após definir
   identificadores, sessões legadas e estratégia de deduplicação.
5. O Web working tree ainda contém a alteração não commitada que remove a
   persistência de conversa e a criação de propostas; ela não foi modificada.
6. As memórias Mimi continuam sem associação formal ao Memorial 2; não foram
   associadas automaticamente.
7. O contrato de narrativa consolidada versionada ainda não existe como ciclo
   separado; a biografia vigente continua sendo o campo único
   `memoriais.biografia`.

## Encaminhamento técnico para o Chat Web

O Web deve:

- manter `context_mode='memorial'` e `memorial_id` no contrato da Edge Function;
- nunca persistir uma coleção vazia após falha de leitura;
- não substituir `conversa_curador` com histórico local incompleto;
- tratar o erro `curator_history_removal_requires_explicit_operation` como
  conflito de histórico e recarregar a conversa;
- continuar usando `curator_memorial_history_pending` uma fonte por vez;
- tratar `409` como idempotência;
- persistir mensagens somente quando a implementação estiver alinhada com o
  trigger de preservação;
- usar `select(...).maybeSingle()` em updates de memória e tratar `data=null`
  como zero linhas afetadas;
- não alterar participantes/compartilhamentos diretamente em coleções
  parciais;
- usar `substituir_permissoes_memoria` para um papel explícito, quando o
  contrato Web for atualizado;
- manter participação, leitura, edição, contribuição e compartilhamento como
  permissões independentes;
- não associar memórias ao Memorial Mimi por título, texto ou foto;
- não processar as 30 mensagens recuperáveis sem autorização do proprietário.

Nenhum arquivo Web foi modificado. A alteração local que remove persistência e
propostas foi preservada exatamente como encontrada.
