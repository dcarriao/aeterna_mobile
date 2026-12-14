# R21.11 — Rollback

Migration aplicada:

```text
supabase/migrations/20261214210000_r2111_secure_invitation_resolution.sql
```

Antes de qualquer rollback, verificar existência de convites manuais e
solicitações em `convites_familiares_confirmacoes`. Não apagar dados de
produção sem plano de retenção e confirmação operacional.

Ordem segura de reversão funcional:

1. Remover o uso Mobile de `resolver_convite_familiar_autenticado` e dos RPCs
   de confirmação.
2. Revogar a execução dos RPCs R21.11 para `authenticated`.
3. Restaurar as definições anteriores de criação, listagem e aceite a partir de
   `20261214200006_r219_invite_https_link.sql` e
   `20261214120000_r216_transactional_cycles.sql`.
4. Manter as colunas novas e a tabela de confirmações até a auditoria de dados
   terminar; elas são aditivas e permitem recuperação posterior.
5. Só depois remover os objetos novos em janela controlada.

Não reverter `auth-identity-bridge`, não apagar `auth_user_id` e não remover
`merged_into_id` durante rollback sem auditoria de identidade.
