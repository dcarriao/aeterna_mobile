# Sprint M.1 — Validação, rollback e dependências

## Cenários de validação

1. Seed repetido não duplica os seis planos nem os preços.
2. Plano gratuito tem capacidade `50000000`, preço zero e `max_members=1`.
3. Plano pago aceita titular mais nove membros e rejeita o décimo primeiro.
4. Convite para espaço gratuito é rejeitado.
5. Um usuário não consegue possuir dois espaços ativos.
6. Um usuário não consegue estar ativo em dois espaços.
7. Dois registros do mesmo objeto Storage são rejeitados.
8. Conteúdo compartilhado não gera novo objeto de cobrança.
9. Upgrade preserva objetos, owner e espaço.
10. Downgrade acima da franquia abre preservação e não apaga dados.
11. Evento repetido com a mesma chave é rejeitado/ignorado.
12. Dados de outros usuários não são acessíveis por cliente anon.
13. Inicialização repetida cria somente um espaço gratuito por pessoa.
14. Nenhuma operação remove linhas de `memorias`, `fotos` ou `videos`.

## Resultado da validação M.1.1

- Migration aplicada no projeto `zfpvfljmnlgsqiqdxmka`, database `postgres`,
  pelo endpoint Management API em `2026-12-09`; histórico registrou a versão
  `20261209133205` (`sprint_m1_billing_model_20261209`).
- Validação live confirmou as 11 tabelas `billing_*`, seis planos ativos e 12
  preços ativos em BRL (mensal/anual), conforme o catálogo desta migration.
- As tabelas operacionais (`billing_spaces`, `billing_subscriptions`,
  `billing_space_members`, `billing_space_invitations`, objetos, usage,
  entitlements, preservation cases e events) estão vazias. O catálogo contém
  somente seis planos e 12 preços.
- RLS está habilitada em todas as 11 tabelas. Não existem policies nas tabelas
  `billing_*` e a validação de `role_table_grants` não encontrou privilégios
  para `anon` ou `authenticated`.
- Não foram criadas funções de monetização nem houve inicialização de espaços,
  assinaturas ou vínculos para pessoas existentes.

- A ordem de criação é válida: planos precedem preços/espaços; espaços precedem
  assinaturas/membros/objetos; o FK circular de assinatura é adicionado depois
  das duas tabelas existirem.
- A migration agora usa `BEGIN`/`COMMIT`, portanto uma execução em uma sessão
  PostgreSQL transacional é atômica. O `DO` do FK e os seeds são idempotentes.
- O índice `billing_spaces_one_open_owner_idx` impede mais de um espaço não
  fechado por titular. Ele inclui `normal`, `near_limit`, `at_limit`,
  `preservation` e `suspended`; isso é intencional para evitar dois espaços
  durante transições. `closed` é o único estado que libera o titular.
- O máximo de dez membros, a compatibilidade do plano com a franquia e a
  contagem concorrente de membros não são constraints SQL desta migration;
  dependem de RPC/backend transacional futuro.
- O plano ilimitado é representado exclusivamente por `capacity_bytes IS NULL`
  e `max_members=10`; não há valor sentinela.
- O projeto live possui default privileges amplos para tabelas novas (`anon`,
  `authenticated` e `service_role`). A migration foi ajustada para revogar
  explicitamente `anon` e `authenticated` nas tabelas `billing_*`; RLS sem
  policies permanece habilitada como segunda barreira.

## Evidências operacionais previamente confirmadas

- Database: `postgres`.
- Schema: `public`.
- `public.pessoas` existe.
- `pessoas.id` é `bigint`, `NOT NULL`, `PRIMARY KEY`.
- `pessoas.auth_user_id` é `uuid`, nullable, unique.
- `pessoas.auth_id` é `text`, nullable, unique.
- `pessoas.tipo`, `pessoas.situacao` e `pessoas.falecido` existem.
- RLS de `pessoas` está habilitada e não forçada.
- As tabelas `billing_*` foram criadas pela migration M.1 e validadas no schema
  `public` após a aplicação.
- Não foram identificadas funções de monetização.

As evidências de `pessoas` são históricas; a validação desta etapa confirmou as
estruturas novas e seus estados descritos acima.

## Integração operacional do agente

Foi configurado o MCP oficial remoto do Supabase no OpenCode do workspace, com
URL restrita ao projeto `zfpvfljmnlgsqiqdxmka` e grupos `database,docs`. O PAT
permanece no Windows Credential Manager; nenhum token foi gravado na
configuração. Consultas de metadados via MCP foram complementadas pela
Management API para a validação live pós-migration.

## Acesso e privilégios

As novas tabelas terão RLS habilitada e nenhuma policy criada, além do `REVOKE`
explícito de `anon` e `authenticated` na migration. A validação live confirmou
que essas roles não têm `rolbypassrls`; `service_role` tem `rolbypassrls=true`.
Os default privileges live concedem `arwdDxtm` em tabelas novas, razão da
correção explícita. O aplicativo não recebe nem usa `service_role`.

O MCP permaneceu destinado a consultas. A migration foi aplicada separadamente
via Management API, conforme registrado acima.

## Script somente leitura para o SQL Editor

Executar manualmente apenas após autorização, sem consultar dados pessoais:

```sql
select current_database(), current_user, current_schema();

select table_schema, table_name, table_type
from information_schema.tables
where table_schema = 'public'
  and (table_name = 'pessoas' or table_name like 'billing_%')
order by table_name;

select column_name, data_type, udt_name, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in ('pessoas', 'billing_plans', 'billing_plan_prices',
    'billing_subscriptions', 'billing_spaces', 'billing_space_members',
    'billing_space_invitations', 'billing_storage_objects',
    'billing_storage_usage', 'billing_entitlements',
    'billing_preservation_cases', 'billing_events')
order by table_name, ordinal_position;

select tc.table_name, tc.constraint_name, tc.constraint_type,
       kcu.column_name, ccu.table_name as foreign_table_name,
       ccu.column_name as foreign_column_name
from information_schema.table_constraints tc
left join information_schema.key_column_usage kcu
  on kcu.constraint_schema = tc.constraint_schema
 and kcu.constraint_name = tc.constraint_name
left join information_schema.constraint_column_usage ccu
  on ccu.constraint_schema = tc.constraint_schema
 and ccu.constraint_name = tc.constraint_name
where tc.constraint_schema = 'public'
  and (tc.table_name = 'pessoas' or tc.table_name like 'billing_%')
order by tc.table_name, tc.constraint_name, kcu.ordinal_position;

select schemaname, tablename, indexname, indexdef
from pg_indexes
where schemaname = 'public'
  and (tablename = 'pessoas' or tablename like 'billing_%')
order by tablename, indexname;

select n.nspname as schema_name, c.relname as relation_name,
       c.relrowsecurity as rls_enabled,
       c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'r'
  and (c.relname = 'pessoas' or c.relname like 'billing_%')
order by c.relname;

select grantee, table_name, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name like 'billing_%'
  and grantee in ('anon', 'authenticated', 'service_role')
order by grantee, table_name, privilege_type;

select routine_schema, routine_name, routine_type
from information_schema.routines
where routine_schema = 'public'
  and (routine_name like 'billing_%' or routine_name like '%billing%')
order by routine_name;
```

## Rollback não destrutivo

Antes da aplicação, executar backup/schema diff e registrar o checksum da
migration. Em caso de erro, corrigir a migration antes de aplicá-la. Após
aplicação, rollback lógico significa desativar planos, espaços e entitlements
novos, preservando eventos, objetos, usage e conteúdo. Não usar `DROP TABLE`,
`TRUNCATE` ou cascatas destrutivas como rollback de produção.

Se a migration ainda não tiver sido aplicada, o rollback é simplesmente não
executá-la. Se tiver sido aplicada, qualquer remoção estrutural futura exige
uma migration reversa aprovada e validação de dependências.

## Inicialização de usuários existentes

Executar posteriormente em job/RPC server-side, após validar o schema live:

- selecionar somente `pessoas.tipo='humano'` com situação elegível;
- criar espaço `free` se não existir;
- criar membro owner ativo se não existir;
- criar usage inicial como `0` e deixar reconciliação de Storage para M.2;
- não ocultar, bloquear, mover ou excluir conteúdo;
- registrar evento idempotente por pessoa.

## Dependências e riscos

- Schema live foi consultado após a aplicação; nomes, catálogo, RLS, policies,
  grants e contagens foram validados contra as estruturas reais.
- Policies atuais `anon` não são alteradas por esta proposta e não podem ser
  usadas como enforcement comercial.
- A identidade server-side ainda precisa mapear sessão para `pessoas.id`.
- O site não foi auditado; qualquer consumidor compartilhado deve validar os
  nomes e semântica antes de aplicação.
- M.2 deve resolver órfãos, tamanhos e atribuição de objetos existentes.
- OpenAI deve ser movida para backend antes de cobrança comercial.
