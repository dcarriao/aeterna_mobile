# R21.9 - Rollback dos contratos compartilhados

As migrations R21.9 são aditivas e foram aplicadas remotamente somente no
projeto `zfpvfljmnlgsqiqdxmka`:

- `20261214200000_r219_genealogy_contracts`
- `20261214200001_r219_invite_memorial_contracts`
- `20261214200002_r219_map_distinct_fix`
- `20261214200003_r219_invite_token_schema_fix`
- `20261214200004_r219_map_pet_dedup`

O rollback operacional recomendado é primeiro retirar o uso dos contratos do
Mobile e manter as migrations, porque convites e sugestões podem conter dados
criados por usuários. Não executar `DROP` automaticamente.

Se a remoção estrutural for autorizada, executar no Session Pooler, em ordem
reversa, somente após confirmar que não existem sugestões ou convites que
precisem ser preservados:

```sql
drop function if exists public.obter_mapa_familiar_genealogico(bigint, integer);
drop function if exists public.status_memorial_da_pessoa(bigint);
drop function if exists public.recusar_convite_familiar_transacional(bigint);
drop function if exists public.listar_convites_familiares_autenticado();
drop function if exists public.criar_convite_familiar_transacional(text, bigint, text, bigint, text);
drop function if exists public.descartar_sugestao_genealogica(bigint);
drop function if exists public.confirmar_sugestoes_genealogicas(bigint[]);
drop function if exists public.listar_sugestoes_genealogicas(bigint);
drop function if exists public.r219_pessoa_pode_administrar_relacionamento(bigint);
drop table if exists public.pessoas_relacionamento_sugestoes;
drop index if exists public.convites_familiares_token_unique_idx;
```

Esse bloco não foi executado. A Edge `curator-ai` V26 não faz parte do
rollback e não deve ser modificada.
