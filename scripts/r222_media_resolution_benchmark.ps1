param(
  [int]$Repetitions = 10,
  [string]$OutputPath = 'C:\Users\dcarriao\AppData\Local\Temp\opencode\r222_media_resolution_benchmark.json',
  [switch]$CleanupOrphans
)

$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R222MediaCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management = [R222MediaCredential]::Read('SupabaseManagement-aeterna')
$keys = Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{ Authorization="Bearer $management" }
$anon = (@($keys)|Where-Object name -eq 'anon').api_key
$service = (@($keys)|Where-Object name -eq 'service_role').api_key
$base = 'https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run = [guid]::NewGuid().ToString('N')
$email = "r222.media.owner.$run@example.invalid"
$path = "r222/$run/one-media.jpg"
$memoryId = $null
$fotoId = $null
$ownerId = $null
$authUserId = $null
$results = [ordered]@{}

function Json($method,$uri,$headers,$body) {
  Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30)
}
function Sql($query) {
  Json 'Post' 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' @{Authorization="Bearer $management"} @{query=$query}
}
function Timed($action) {
  $watch = [Diagnostics.Stopwatch]::StartNew()
  $value = & $action
  $watch.Stop()
  [ordered]@{status=200;elapsed_ms=[math]::Round($watch.Elapsed.TotalMilliseconds,2);value=$value}
}
function Summarize($samples) {
  $values = @($samples|ForEach-Object {[double]$_.elapsed_ms}|Sort-Object)
  $middle = [int][math]::Floor($values.Count/2)
  $median = if (($values.Count%2)-eq 1) {$values[$middle]} else {($values[$middle-1]+$values[$middle])/2}
  [ordered]@{repetitions=$values.Count;median_ms=[math]::Round($median,2);max_ms=[math]::Round(($values|Measure-Object -Maximum).Maximum,2);min_ms=[math]::Round(($values|Measure-Object -Minimum).Minimum,2);samples=$samples}
}
function RpcTimed($jwt,$name,$params) {
  Timed { Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
}
function SignTimed($jwt) {
  Timed { Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/sign/fotos/$path" -Headers @{apikey=$anon;Authorization="Bearer $jwt"} -ContentType 'application/json' -Body (@{expiresIn=3600}|ConvertTo-Json) }
}
function AuditTimed($jwt) {
  RpcTimed $jwt 'record_storage_event' @{p_action='url_issued';p_bucket='fotos';p_path=$path;p_metadata=@{fixture=$run;ttl_seconds=3600}}
}
function NormalizeLocal($value) {
  $normalized = $value.Trim().Replace('\','/')
  $normalized = ($normalized -split '\?')[0]
  $normalized = ($normalized -split '#')[0]
  return $normalized.TrimStart('/')
}

if ($CleanupOrphans) {
  $owners = @(Sql "select id,email from public.pessoas where email like 'r222.media.owner.%@example.invalid'")
  foreach ($row in $owners) {
    $fixtureRun = ($row.email -replace '^r222\.media\.owner\.|@example\.invalid$','')
    $fixturePath = "r222/$fixtureRun/one-media.jpg"
    try { Invoke-RestMethod -Method Delete -Uri "$base/storage/v1/object/fotos/$fixturePath" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null } catch {}
    Sql "delete from public.security_access_audit where metadata->>'fixture'='$fixtureRun'; delete from public.memoria_fotos where memoria_id in (select id from public.memorias where usuario_id=$($row.id)); delete from public.memorias where usuario_id=$($row.id); delete from public.fotos where usuario_id=$($row.id); delete from public.auth_identity_migration_events where pessoa_id=$($row.id); delete from public.pessoas where id=$($row.id);"|Out-Null
    $users = @(Sql "select id from auth.users where email='$($row.email)'")
    foreach ($user in $users) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($user.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null } catch {} }
  }
  [ordered]@{cleanup_orphans=$owners.Count}
  exit 0
}

try {
  $owner = Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$email;password="R222Media!$run";nome='R222 Media Owner';sobrenome='Fixture'}
  $jwt = $owner.access_token
  $ownerId = [int]$owner.pessoa_id
  $authUserId = $owner.auth_user_id
  $serviceHeaders = @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}

  $memory = @(Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorias" -Headers $serviceHeaders -ContentType 'application/json' -Body (@{titulo="R222 media $run";conteudo='Synthetic media fixture';usuario_id=$ownerId;visibilidade='privado'}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json
  $memoryId = [int]$memory[0].id
  $foto = @(Invoke-WebRequest -Method Post -Uri "$base/rest/v1/fotos" -Headers $serviceHeaders -ContentType 'application/json' -Body (@{titulo='R222 synthetic photo';caminho_arquivo=$path;usuario_id=$ownerId;visibilidade='privado'}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json
  $fotoId = [int]$foto[0].id
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memoria_fotos" -Headers $serviceHeaders -ContentType 'application/json' -Body (@{memoria_id=$memoryId;foto_id=$fotoId}|ConvertTo-Json) -UseBasicParsing|Out-Null
  $bytes = [byte[]](0xFF,0xD8,0xFF,0xD9)
  Invoke-WebRequest -Method Post -Uri "$base/storage/v1/object/fotos/$path" -Headers @{apikey=$service;Authorization="Bearer $service";'x-upsert'='true'} -ContentType 'image/jpeg' -Body $bytes -UseBasicParsing|Out-Null

  $canonical = RpcTimed $jwt 'storage_canonical_reference' @{p_reference="https://zfpvfljmnlgsqiqdxmka.supabase.co/storage/v1/object/sign/fotos/${path}?token=fixture";p_bucket_hint='fotos'}
  $matches = RpcTimed $jwt 'storage_reference_matches' @{p_bucket='fotos';p_path=$path;p_reference="fotos/$path";p_bucket_hint='fotos'}
  $authorized = RpcTimed $jwt 'pessoa_pode_acessar_midia' @{p_bucket='fotos';p_path=$path}
  $localSamples = for ($i=0;$i -lt $Repetitions;$i++) { Timed { 1..1000 | ForEach-Object { NormalizeLocal "https://zfpvfljmnlgsqiqdxmka.supabase.co/storage/v1/object/sign/fotos/$path?token=fixture" } | Out-Null } }
  $signSamples = for ($i=0;$i -lt $Repetitions;$i++) { SignTimed $jwt }
  $auditSamples = for ($i=0;$i -lt $Repetitions;$i++) { AuditTimed $jwt }
  $storageStats = Sql "select calls,total_exec_time,mean_exec_time,max_exec_time,rows,query from pg_stat_statements where query ilike '%storage.objects%' and query ilike '%name COLLATE%' order by total_exec_time desc limit 5;"
  $auditCount = Sql "select count(*)::int as total from public.security_access_audit where metadata->>'fixture'='$run';"
  $results = [ordered]@{
    run=$run;owner_id=$ownerId;memory_id=$memoryId;foto_id=$fotoId;path=$path;repetitions=$Repetitions
    canonical=$canonical;matches=$matches;authorization=$authorized
    local_normalization=Summarize $localSamples
    signed_url=Summarize $signSamples
    audit_event=Summarize $auditSamples
    audit_rows=$auditCount;storage_stats=$storageStats;cleanup='pending'
  }
} finally {
  try {
    if ($fotoId) { Sql "delete from public.security_access_audit where metadata->>'fixture'='$run'; delete from public.memoria_fotos where foto_id=$fotoId; delete from public.fotos where id=$fotoId;"|Out-Null }
    if ($memoryId) { Sql "delete from public.memorias where id=$memoryId;"|Out-Null }
    Sql "delete from storage.objects where bucket_id='fotos' and name='$path'; delete from public.auth_identity_migration_events where pessoa_id=$ownerId; delete from public.pessoas where id=$ownerId;"|Out-Null
    if ($authUserId) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$authUserId" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null } catch {} }
    $results.cleanup='fixture memory, photo, object, audit rows and Auth identity removed'
  } catch { $results.cleanup='cleanup_error_sanitized' }
}
$results | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
$results
