# R218 - Artefato de rollback da Edge V24

Rollback preparado antes da publicação da operação de biografia integral R21.8.

- Projeto: `zfpvfljmnlgsqiqdxmka`
- Função: `curator-ai`
- Referência imutável da V24: `4503716`
- Estado esperado: `ACTIVE`
- `verify_jwt`: `false`
- Fonte: `supabase/functions/curator-ai/index.ts` no commit `4503716`

O rollback usa a referência Git anterior, que não contém `biography_generation`.
Não há segredos neste artefato. Para executá-lo sem alterar o worktree atual:

```powershell
$rollback = 'C:\Users\dcarriao\AppData\Local\Temp\aeterna-r218-v24-rollback'
git worktree add --detach $rollback 4503716
npx --yes supabase@latest functions deploy curator-ai --project-ref zfpvfljmnlgsqiqdxmka --no-verify-jwt --workdir $rollback --yes
git worktree remove $rollback --force
```

Depois do redeploy, confirmar a versão remota, `verify_jwt=false`, autenticação
JWT feita pela própria função e o contrato de resposta da V24.
