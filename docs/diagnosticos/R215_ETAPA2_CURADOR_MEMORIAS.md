# R215 - Etapa 2 - Curador de memórias

## Estado

Etapa validada em fixture sintética autenticada. A migration R22 permaneceu
suspensa e não foi aplicada. O Web não foi alterado e nenhum build foi gerado.

## Causa do PGRST301

O JWT era válido: `alg=ES256`, três segmentos, `aud=authenticated`, emissor
`https://zfpvfljmnlgsqiqdxmka.supabase.co/auth/v1`, `sub` presente e expiração
posterior ao horário da validação. `/auth/v1/user` respondeu 200 e uma RPC
autenticada existente respondeu 200.

O erro estava no harness PowerShell, não no Auth nem no banco. A expressão:

```powershell
"Bearer $owner.access_token"
```

anexava `.access_token` ao valor interpolado. A forma correta é:

```powershell
"Bearer $($owner.access_token)"
```

ou concatenação explícita. O procedimento foi corrigido sem alterar secrets,
configuração, autenticação ou RLS.

## Contrato moderno

- Sessões sem `memorial_id` podem representar o editor de uma memória nova.
- `curator_sessao_contexto` fornece contrato semântico estruturado.
- `curator_begin_operation` mantém idempotência por sessão e chave.
- Operações de memória não tentam criar proposta biográfica sem memorial.
- O Mobile usa a operação moderna para perguntas e narrativa.
- A Edge Function recebe `operation_mode` e exclui metadados administrativos do
  corpo narrativo.

## Fixture Morumbi

Fixture autenticada isolada, removida após o teste:

- autor masculino realiza o gol;
- participante feminina filma o acontecimento;
- uma reclamação sobre perguntas repetidas é enviada como mensagem posterior;
- narrativa gerada por LLM real.

Resultado verificado:

- continuidade da sessão: confirmada;
- mesma chave idempotente: mesma operação;
- autoria masculina do gol: presente;
- participante feminina e ação de filmar: presentes;
- reclamação sobre ferramenta na narrativa: ausente.

## Limitação pendente

A fixture confirmou autoria, participante, ação e filtragem da reclamação. A
perspectiva explícita `primeira_pessoa` ainda requer uma opção estruturada de
perspectiva no payload de criação da sessão; o contrato atual retornou
`nao_informada` quando a fixture não forneceu essa opção.
