# R215 - Artefato de rollback da Edge V19

Capturado antes da substituicao autorizada da função `curator-ai`.

- Projeto: `zfpvfljmnlgsqiqdxmka`
- Função: `curator-ai`
- Versão remota anterior: `19`
- Estado: `ACTIVE`
- `verify_jwt`: `false`
- SHA-256 do `index.ts` baixado: `48377E1D49066CB1F775D25E16EA1D46055E6C7541032863C6E5037F1A68CE77`
- Artefato local: `C:\Users\dcarriao\AppData\Local\Temp\opencode\r215_edge_v19_rollback\supabase\functions\curator-ai\index.ts`

O artefato foi baixado com o Supabase CLI antes do deployment e não contém
segredos. Para rollback, a partir da pasta que contém o diretório `supabase`:

```powershell
npx --yes supabase@latest functions deploy curator-ai --remote=zfpvfljmnlgsqiqdxmka --no-verify-jwt --use-api --yes
```

O rollback deve ser executado apontando `--workdir` para a cópia do artefato,
com a credencial fornecida somente por variável de ambiente do processo. Depois
do redeploy, confirmar a nova versão remota, `verify_jwt=false`, autenticação
JWT feita pela própria função e os campos do contrato de resposta.
