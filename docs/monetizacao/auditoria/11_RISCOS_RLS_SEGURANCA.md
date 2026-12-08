# 11 — Riscos de RLS e segurança (monetização)

**Sem alterar políticas.** Evidência = SQL versionado no repo (`mvp_anon_policies.sql`, `auditoria_app_supabase_fix.sql`, sprints RLS). Policies **efetivas** em produção podem divergir — validar no Dashboard (NÃO DETERMINADO live).

---

## Estado documentado

```text
Conclusão: Múltiplas tabelas core têm policies anon com using (true) / with check (true), tipicamente rotuladas MVP temporário.
Evidência: create policy "mvp anon select|insert|update|delete ..." using (true)
Arquivo: supabase/mvp_anon_policies.sql; supabase/auditoria_app_supabase_fix.sql
Confiança: ALTA (no repo); MÉDIA (se produção aplicou 100%)
Limitação: App autentica identidade em SharedPreferences, não como JWT de usuário nas queries anon.
```

Storage (documentado):

- insert/select/delete em `storage.objects` para `anon` se `bucket_id = 'fotos'` e `name like 'usuario_%/app_mobile/%'`.
- **Não** amarra o prefixo ao `pessoas.id` autenticado via `auth.uid()` — qualquer anon que conheça a key pode subir sob qualquer `usuario_N/...` (em tese).

```text
Conclusão: Enforcement de quota só no Flutter é insuficiente sob o modelo anon atual.
Evidência: policies storage + tabelas using true; client usa SUPABASE_ANON_KEY
Arquivo: lib/services/supabase_service.dart; SQL acima
Confiança: ALTA
```

`service_role` não está no app mobile (correto). Site pode usá-la — NÃO DETERMINADO.

---

## Riscos futuros mapeados

| Cenário | Risco com RLS atual | Notas |
|---------|---------------------|-------|
| Titular consultar consumo de todos do espaço | Sem modelo de espaço; SELECT aberto em fotos/videos permite ler metadados alheios | Precisa policy por membership |
| Participante consultar consumo do espaço | Idem | Agregado deve ser RPC segura |
| Participante enviar conteúdo | Upload anon por path pattern | Precisa validar membership + quota server-side |
| Titular remover participante | Hoje não há espaço comercial; delete em tabelas aberto | Cascata de acesso ≠ apagar bytes |
| Ver conteúdo preservado vs oculto | Não existe flag; tudo legível se SELECT true | Preservação exige filtro server-side |
| Restauração conta freeze | Import `.etr` com writes amplos | Perigoso com anon aberto |
| Import `.etr` | Injeção de linhas/arquivos | Só service role + validação |
| Refs a usuários excluídos | Soft-delete parcial | Policies futuras não devem quebrar joins |
| Acesso a arquivo após remoção do participante | Public URL pode continuar resolvendo objeto | URLs públicas vs signed |
| Compartilhamento entre espaços diferentes | Sem entidade espaço | Vazamento cross-tenant se mal modelado |
| Bypass de limite no limite | Cliente honesto vs curl anon | **Crítico** para M.3 |

---

## Auth relacionado

- Senhas em `pessoas` (SHA-256+salt) legíveis/atualizáveis sob policy update anon em `pessoas` (documentado) → risco de segurança **pré-existente**, agrava monetização (troca de titularidade).  
- Contas sem `auth.users` não se beneficiam de RLS baseada em `auth.uid()` sem migração.

---

## Direção conceitual (sem SQL nesta sprint)

1. Identidade de request = JWT (`auth.uid()` ↔ `pessoas.auth_user_id`) **ou** Edge Functions com service role validando sessão app.  
2. Policies por `billing_space_members`.  
3. Uploads via signed upload ou function que checa quota.  
4. Migrar de URLs públicas eternas para signed URLs quando possível (breaking change — planejar).  
5. Tratar fechamento de RLS como **pré-requisito** de cobrança confiável (pode ser sprint paralela de segurança).
