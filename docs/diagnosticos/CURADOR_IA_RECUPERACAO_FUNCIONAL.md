# Recuperação funcional do Curador IA

## Estado final

Atualização desta etapa: a função evoluiu para a versão 6 para recuperar
contexto autorizado no backend. Os detalhes de relacionamentos, histórico e
conhecimento estão em `CURADOR_CONTEXTO_E_CONHECIMENTO.md`.

O bloqueio Web foi reproduzido e corrigido no backend compartilhado. A causa
comprovada era o preflight CORS: a Edge Function implantada recebia `OPTIONS`
e retornava `405 Method not allowed`. O navegador, portanto, não chegava a
enviar o `POST` autenticado para a OpenAI.

Correção aplicada em `supabase/functions/curator-ai/index.ts`:

- `OPTIONS` agora retorna `204`;
- CORS permite `https://aeterna.streamlit.app`, os hosts oficiais legados e
  desenvolvimento local;
- origem desconhecida retorna `403`;
- respostas de erro e respostas OpenAI carregam os headers CORS;
- `verify_jwt` permaneceu habilitado;
- não foi usado `Access-Control-Allow-Origin: *` na função;
- nenhum segredo foi adicionado ao aplicativo ou ao repositório.

## Deployment efetivo

Consulta realizada pelo Supabase CLI no projeto `zfpvfljmnlgsqiqdxmka`:

| campo | valor |
|---|---|
| função | `curator-ai` |
| status | `ACTIVE` |
| versão antes | `2` |
| versão depois | `3` |
| `verify_jwt` | `true` |
| código remoto após deploy | idêntico ao código versionado |
| SHA-256 local/remoto | `655DEC38FB73916EE70965852B28344608C8B3461A3747FC74DE60E9897EB092` |

O deploy foi realizado com `npx supabase functions deploy curator-ai --yes`.
O Docker local não estava ativo, mas o deploy remoto concluiu e a função ficou
ativa na versão 3.

## Secrets e OpenAI

Foi consultada a lista remota de secrets sem registrar seus valores. Os nomes
necessários estão presentes:

- `OPENAI_API_KEY`;
- `SUPABASE_URL`;
- `SUPABASE_ANON_KEY`;
- `SUPABASE_SERVICE_ROLE_KEY`;
- `SUPABASE_JWKS`.

Os quatro testes autenticados retornaram resposta real da OpenAI com status
`200`, comprovando que a chave existe, é aceita e que o modelo configurado
`gpt-4o-mini` estava disponível durante o teste. Não há evidência de erro de
crédito, faturamento ou quota no momento da validação. A API pode retornar
`429` futuramente por quota, mas a função repassa esse status ao cliente.

## Cadeia de identidade

O teste usou uma conta temporária criada pela função existente
`auth-identity-bridge`, com dados sintéticos e senha aleatória:

1. Bridge recebeu a requisição e retornou `200`.
2. Foi recebida uma sessão JWT legítima.
3. `curator-ai` aceitou o JWT e resolveu `pessoas.id` pela identidade Auth.
4. Quatro chamadas OpenAI foram executadas.
5. A pessoa temporária, o usuário Auth e os eventos de auditoria foram
   removidos ao final.

Isso também valida a compatibilidade da cadeia com a ponte de autenticação.
Contas migradas com `auth_user_id` passam pelo mesmo mapeamento canônico; a
função não usa e-mail como autorização nem confia em IDs legados.

## Contratos comprovados

### V2

Chamadas reais autenticadas:

- perguntas contextuais: `200`, resposta não vazia em
  `choices[0].message.content`;
- pergunta adaptativa: `200`, resposta contendo pergunta contextual;
- narrativa: `200`, narrativa contínua em português, sem chamada direta do
  aplicativo à OpenAI.

### V3 / Memorial

Chamada real autenticada com `response_format: { type: "json_object" }`:

- status `200`;
- JSON retornado com `resposta`;
- `perguntas_complementares`;
- `lacunas`;
- `duplicidades`;
- `contradicoes`;
- `proposta_biografica`;
- `evidencias`;
- `fontes`.

O Mobile e o Web usam o mesmo payload OpenAI compatível com a função. A
implementação Mobile já processa esse contrato em
`LegacyCuratorService.conversarMemorial`; o Web usa o mesmo contrato em
`web/src/features/curator/curatorService.ts`, arquivo consultado somente para
comparação.

Os cenários preservados incluem criação/edição contextual de memória,
perguntas adaptativas, narrativa, conversa histórica, Curador do Memorial e
extração de proposta biográfica. A Edge Function continua sendo um proxy
genérico, sem arquitetura paralela de IA.

## Segurança e limites

- JWT ausente: gateway respondeu `401`.
- Origem Web autorizada: preflight respondeu `204` com origem específica.
- Origem desconhecida: preflight respondeu `403`.
- `verify_jwt=true` permaneceu ativo após o deploy.
- Identidade é validada por `supabase.auth.getUser` e depois mapeada em
  `pessoas` por `auth_user_id` ou `auth_id`.
- Rate limit permanece em 20 requisições por pessoa por janela de 60 segundos.
- Timeout OpenAI permanece em 25 segundos.
- `OPENAI_API_KEY` só é lida na Edge Function.
- Conteúdo privado dos testes não foi registrado em logs técnicos.


O CLI instalado não possui subcomando de leitura de logs de Edge Functions.
Foram usadas como evidência operacional o inventário remoto da função, o hash
do código baixado, os status HTTP do endpoint e as respostas reais da OpenAI.
O dashboard Supabase continua sendo a fonte para logs detalhados de runtime,
tokens e cobrança.

## Web: encaminhamento técnico

Antes da correção, o cliente Web chamava corretamente
`supabase.functions.invoke('curator-ai', ...)`, mas o browser era bloqueado no
preflight porque a função não respondia `OPTIONS`. Não foi identificada
incompatibilidade de payload entre o Web e a função.

Contrato esperado pelo cliente:

```json
{
  "model": "gpt-4o-mini",
  "messages": [{"role": "system", "content": "..."}],
  "temperature": 0.4,
  "max_tokens": 800,
  "response_format": {"type": "json_object"}
}
```

Resposta esperada para o cliente:

```json
{
  "choices": [
    {"message": {"content": "..."}}
  ]
}
```

O Chat Web precisa apenas consumir a função novamente após o redeploy. Nenhum
arquivo do projeto Web foi modificado nesta entrega.

## Validação local e remota

- `flutter test --no-pub`: suíte existente passou com 26 testes.
- `flutter analyze --no-pub`: 0 erros; warnings/info preexistentes.
- Preflight `https://aeterna.streamlit.app`: `204`.
- Preflight `http://localhost:5173`: `204`.
- Preflight origem desconhecida: `403`.
- Requisição sem autenticação: `401`.
- Bridge temporário: `200`.
- V2 perguntas: `200`.
- V2 adaptativa: `200`.
- V2 narrativa: `200`.
- V3 Memorial estruturado: `200`.

Não foi gerado build, não houve alteração de versão, pagamentos não foram
retomados e nenhum dado histórico foi usado como fixture.

## Limitações efetivas

- Logs detalhados, tokens consumidos e status financeiro devem ser acompanhados
  no dashboard Supabase/OpenAI; o CLI disponível não oferece leitura de logs.
- O teste real comprovou a infraestrutura e os contratos, mas não substitui a
  homologação física do aplicativo.
- A versão permanece `1.0.0+82`; a geração da `1.0.0+83` continua bloqueada até
  validação dos clientes compartilhados.

## Commit

Correção publicada em `origin/master`; o identificador final está registrado
no handoff desta entrega.
