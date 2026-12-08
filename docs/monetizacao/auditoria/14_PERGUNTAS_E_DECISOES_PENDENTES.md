# 14 — Perguntas e decisões pendentes

Itens que **bloqueiam** ou **qualificam** implementação. Não inventar resposta sem evidência.

---

## Produto / comercial

1. Contribuição de membro A no memorial de B: bytes contam no espaço de A (uploader) ou de B (dono do memorial)?  
2. Avatar de contato/pet criado por A: conta no espaço de A sempre?  
3. Titular cancela e sai do espaço: participantes herdam free individual ou ficam em preservação coletiva?  
4. Membro removido do espaço: mídias que ele owned permanecem no espaço do titular ou migram?  
5. Plano ilimitado: qual política de abuso (só “depois”)?  
6. Retenção de `.etr` de contas `freeze` na plataforma? (**proibido inventar prazo**)  
7. Grace period de cobrança antes de Preservação?

---

## Identidade / auth

8. Migrar 100% para Supabase Auth antes de RLS por `auth.uid()`, ou Edge Functions validam sessão app?  
9. Contas só-hash (`auth_user_id` null): % em produção? (**NÃO DETERMINADO** — precisa SELECT)  
10. Reusar tabela `planos` / `interesses_planos` ou criar `billing_*` limpo?

---

## Storage / medição

11. Lista real de buckets e policies no Dashboard (vs SQL do repo).  
12. Volume de órfãos e paths fora de `usuario_%/app_mobile/%`.  
13. Site usa os mesmos paths? (**bloqueado** — repo ausente)  
14. Manter `getPublicUrl` ou migrar para signed URLs (breaking)?

---

## Atividade / Freeze

15. Quais eventos contam como “atividade” para o relógio de 1 ano?  
16. Restore de SharedPreferences conta? (recomendação M.0: não sozinho)

---

## Exclusão / `.etr`

17. Anonimização de `pessoas` referenciadas em memórias de terceiros: formato do display name?  
18. Memórias em que o excluído é só participante: o que exportar no `.etr` dele?  
19. Idioma/estrutura mínima do `.etr` (zip+json? encrypted container?) — M.8.

---

## Segurança

20. Cronograma para fechar policies `using (true)` antes de cobrar de verdade?  
21. Rotação da anon key se já vazou em builds públicos?

---

## Site

22. Path do repositório Streamlit para desbloquear seção 10.  
23. O site já escreve `usuarios.ultimo_acesso` ou usa `planos`?

---

## Decisões que M.0 **não** toma (explícito)

- Entidade final de titular (só recomendação preliminar → `pessoas.id`).  
- Schema SQL concreto.  
- Algoritmo criptográfico do `.etr`.  
- Prazo de exclusão de `.etr` em freeze.  
- Implementação StoreKit/Play.
