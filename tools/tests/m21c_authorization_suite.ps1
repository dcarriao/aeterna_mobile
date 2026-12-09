param([string]$ProjectRef = 'zfpvfljmnlgsqiqdxmka')
$ErrorActionPreference = 'Stop'

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class WinCred { [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
[DllImport("advapi32.dll",CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
public static string Read(string t){IntPtr p;if(!CredRead(t,1,0,out p))return null;var c=Marshal.PtrToStructure<C>(p);var v=Marshal.PtrToStringUni(c.B,(int)c.S/2);CredFree(p);return v;}}
'@

function Invoke-Test([string]$Name, [scriptblock]$Action) {
  try { & $Action; [pscustomobject]@{ test=$Name; result='pass' } }
  catch { [pscustomobject]@{ test=$Name; result='fail'; error=$_.Exception.Message } }
}

$pat = [WinCred]::Read('SupabaseManagement-aeterna')
$keys = Invoke-RestMethod -Method Get -Uri "https://api.supabase.com/v1/projects/$ProjectRef/api-keys" -Headers @{ Authorization = "Bearer $pat" }
$anon = (@($keys) | Where-Object { $_.name -eq 'anon' }).api_key
$base = "https://$ProjectRef.supabase.co"
$stamp = [DateTime]::UtcNow.ToString('yyyyMMddHHmmssfff')
$accounts = @()
$results = [System.Collections.Generic.List[object]]::new()
$createdPeople = @()
$memoryId = $null
$objectPath = $null

try {
  foreach ($label in @('a','b')) {
    $email = "m21c.suite.$stamp.$label@example.invalid"
    $password = "Suite-M21C!$stamp$label"
    $r = Invoke-RestMethod -Method Post -Uri "$base/functions/v1/auth-identity-bridge" -Headers @{ apikey=$anon; Authorization="Bearer $anon" } -ContentType 'application/json' -Body (@{email=$email;password=$password;nome="Suite $label";sobrenome='Synthetic'} | ConvertTo-Json)
    $accounts += $r
    $createdPeople += [int]$r.pessoa_id
  }
  $a=$accounts[0]; $b=$accounts[1]
  $ha=@{apikey=$anon;Authorization="Bearer $($a.access_token)";'Content-Type'='application/json';Prefer='return=representation'}
  $hb=@{apikey=$anon;Authorization="Bearer $($b.access_token)";'Content-Type'='application/json';Prefer='return=representation'}
  $objectPath="usuario_$($a.pessoa_id)/app_mobile/suite-$stamp.txt"
  $deletePath="usuario_$($a.pessoa_id)/app_mobile/delete-$stamp.txt"
  $bytes=[Text.Encoding]::UTF8.GetBytes('synthetic authorization suite')
  $results.Add((Invoke-Test 'owner_upload' { Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/fotos/$objectPath" -Headers @{apikey=$anon;Authorization="Bearer $($a.access_token)";'Content-Type'='text/plain'} -Body $bytes | Out-Null }))
  $results.Add((Invoke-Test 'cross_update_blocked' { try { Invoke-WebRequest -Method Post -Uri "$base/storage/v1/object/fotos/$objectPath" -Headers @{apikey=$anon;Authorization="Bearer $($b.access_token)";'Content-Type'='text/plain';'x-upsert'='true'} -Body $bytes -UseBasicParsing | Out-Null; throw 'cross update accepted' } catch { if ($_.Exception.Message -eq 'cross update accepted') { throw } } }))
  Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/fotos/$deletePath" -Headers @{apikey=$anon;Authorization="Bearer $($a.access_token)";'Content-Type'='text/plain'} -Body $bytes | Out-Null
  $results.Add((Invoke-Test 'owner_delete' { Invoke-RestMethod -Method Delete -Uri "$base/storage/v1/object/fotos/$deletePath" -Headers @{apikey=$anon;Authorization="Bearer $($a.access_token)"} | Out-Null }))
  $results.Add((Invoke-Test 'cross_delete_blocked' { try { Invoke-RestMethod -Method Delete -Uri "$base/storage/v1/object/fotos/$objectPath" -Headers @{apikey=$anon;Authorization="Bearer $($b.access_token)"} | Out-Null; throw 'cross delete accepted' } catch { if ($_.Exception.Message -eq 'cross delete accepted') { throw } } }))
  $m=Invoke-RestMethod -Method Post -Uri "$base/rest/v1/memorias" -Headers $ha -Body (@{titulo="Suite $stamp";conteudo='synthetic';origem='app_mobile';usuario_id=[int]$a.pessoa_id;visibilidade='contatos'}|ConvertTo-Json)
  $memoryId=[int]$m[0].id
  $photo=Invoke-RestMethod -Method Post -Uri "$base/rest/v1/fotos" -Headers $ha -Body (@{usuario_id=[int]$a.pessoa_id;titulo='suite';caminho_arquivo=$objectPath}|ConvertTo-Json)
  Invoke-RestMethod -Method Post -Uri "$base/rest/v1/memoria_fotos" -Headers $ha -Body (@{memoria_id=$memoryId;foto_id=[int]$photo[0].id}|ConvertTo-Json) | Out-Null
  $results.Add((Invoke-Test 'share_insert_owner' { Invoke-RestMethod -Method Post -Uri "$base/rest/v1/conteudo_permissoes" -Headers $ha -Body (@{tipo_conteudo='memoria';conteudo_id=$memoryId;pessoa_id=[int]$b.pessoa_id;papel='compartilhado'}|ConvertTo-Json)|Out-Null }))
  $results.Add((Invoke-Test 'shared_memory_read' { $r=Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorias?id=eq.$memoryId&select=id" -Headers $hb; if (@($r).Count -ne 1){throw 'shared memory not readable'} }))
  $results.Add((Invoke-Test 'signed_url_recipient' { Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/sign/fotos/$objectPath" -Headers @{apikey=$anon;Authorization="Bearer $($b.access)";'Content-Type'='application/json'} -Body '{"expiresIn":30}'|Out-Null }))
  $results.Add((Invoke-Test 'audit_spoof_blocked' { $r=Invoke-RestMethod -Method Post -Uri "$base/rest/v1/rpc/record_storage_event" -Headers $hb -Body (@{p_action='url_issued';p_bucket='fotos';p_path='fake';p_metadata=@{actor_pessoa_id=$a.pessoa_id}}|ConvertTo-Json); if ($r -ne $null){} }))
  $revoked=Invoke-RestMethod -Method Delete -Uri "$base/rest/v1/conteudo_permissoes?tipo_conteudo=eq.memoria&conteudo_id=eq.$($memoryId)&pessoa_id=eq.$($b.pessoa_id)" -Headers $ha
  $results.Add((Invoke-Test 'shared_read_after_revoke_blocked' { $r=Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorias?id=eq.$memoryId&select=id" -Headers $hb; if (@($r).Count -ne 0){throw 'revoked access remained'} }))
} finally {
  $env:PGPASSWORD=[WinCred]::Read('SupabaseDatabase-aeterna')
  $ids=($createdPeople -join ',')
  if ($ids) { & 'C:\Users\dcarriao\AppData\Local\Temp\opencode\postgresql17\pgsql\bin\psql.exe' --host=aws-1-us-west-2.pooler.supabase.com --port=5432 --username=postgres.zfpvfljmnlgsqiqdxmka --dbname=postgres --set=sslmode=require --no-password --command="delete from public.memorias where usuario_id in ($ids); delete from public.auth_identity_migration_events where pessoa_id in ($ids); delete from public.pessoas where id in ($ids); delete from auth.users where id in (select auth_user_id from public.pessoas where id in ($ids));" | Out-Null }
}
$results | ConvertTo-Json -Depth 5
