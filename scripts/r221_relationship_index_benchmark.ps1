param(
  [ValidateSet('baseline','after','cleanup','cleanup-orphans')][string]$Phase,
  [string]$StatePath = 'C:\Users\dcarriao\AppData\Local\Temp\opencode\r221_relationship_index_benchmark.json',
  [int]$Repetitions = 15
)

$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R221RelationshipCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management = [R221RelationshipCredential]::Read('SupabaseManagement-aeterna')
$keys = Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{ Authorization="Bearer $management" }
$anon = (@($keys)|Where-Object name -eq 'anon').api_key
$service = (@($keys)|Where-Object name -eq 'service_role').api_key
$base = 'https://zfpvfljmnlgsqiqdxmka.supabase.co'
$stateParent = Split-Path -Parent $StatePath
if (-not (Test-Path -LiteralPath $stateParent)) { throw "state_parent_missing:$stateParent" }

function Json($method,$uri,$headers,$body) {
  Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30)
}
function Sql($query) {
  Json 'Post' 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' @{Authorization="Bearer $management"} @{query=$query}
}
function TimedGet($uri,$jwt) {
  $watch = [Diagnostics.Stopwatch]::StartNew()
  $response = Invoke-WebRequest -Method Get -Uri $uri -Headers @{apikey=$anon;Authorization="Bearer $jwt"} -UseBasicParsing
  $watch.Stop()
  [ordered]@{ status=[int]$response.StatusCode; elapsed_ms=[math]::Round($watch.Elapsed.TotalMilliseconds,2); bytes=$response.RawContentLength }
}
function Summary($samples) {
  $values = @($samples | ForEach-Object { [double]$_.elapsed_ms } | Sort-Object)
  $middle = [int][math]::Floor($values.Count / 2)
  $median = if (($values.Count % 2) -eq 1) { $values[$middle] } else { ($values[$middle - 1] + $values[$middle]) / 2 }
  [ordered]@{ repetitions=$values.Count; median_ms=[math]::Round($median,2); max_ms=[math]::Round(($values | Measure-Object -Maximum).Maximum,2); min_ms=[math]::Round(($values | Measure-Object -Minimum).Minimum,2); samples=$samples }
}
function StatsSnapshot {
  @(Sql "select queryid,calls,total_exec_time,mean_exec_time,max_exec_time,rows,query from pg_stat_statements where query ilike '%pessoas_relacionamentos%' and query ilike '%pgrst_source%' order by queryid;")
}
function PolicySnapshot {
  @(Sql "select tablename,policyname,cmd,qual,with_check from pg_policies where schemaname='public' and tablename in ('pessoas','pessoas_relacionamentos') order by tablename,policyname;")
}
function PlanSnapshot($ownerId,$ids) {
  $array = ($ids -join ',')
  $relationshipPlan = Sql "explain (analyze, buffers, format json) select id,pessoa_a_id,pessoa_b_id,tipo from public.pessoas_relacionamentos where pessoa_a_id=$ownerId or pessoa_b_id=$ownerId;"
  $peoplePlan = Sql "explain (analyze, buffers, format json) select id,nome,sobrenome,tipo,falecido from public.pessoas where id=any(array[$array]::bigint[]);"
  [ordered]@{ relationship=$relationshipPlan; people=$peoplePlan }
}
function RunBenchmark($state) {
  $results = [ordered]@{}
  foreach ($kind in @('people','relationships')) {
    $samples = for ($i=0; $i -lt $Repetitions; $i++) {
      if ($kind -eq 'people') { TimedGet $state.people_url $state.owner_jwt }
      else { TimedGet $state.relationships_url $state.owner_jwt }
    }
    $results[$kind] = Summary $samples
  }
  $results
}

if ($Phase -eq 'baseline') {
  $run = [guid]::NewGuid().ToString('N')
  $ownerEmail = "r221.index.owner.$run@example.invalid"
  $step = 'create_owner'
  $owner = Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$ownerEmail;password="R221Index!$run";nome='R221 Index Owner';sobrenome='Fixture'}
  $ownerJwt = $owner.access_token
  $ownerId = [int]$owner.pessoa_id
  $step = 'create_people'
  $peopleBody = @(
    1..320 | ForEach-Object { @{nome="R221 Synthetic Person $run $_";sobrenome='Fixture';tipo='humano';situacao='pendente';falecido=$false;criado_por_id=$null} }
  )
  $ownerHeaders = @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body ($peopleBody|ConvertTo-Json -Depth 10) -UseBasicParsing|Out-Null
  $namePattern = [uri]::EscapeDataString("R221 Synthetic Person $run*")
  $people = @(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/pessoas?select=id,nome&nome=like.$namePattern&order=id" -Headers $ownerHeaders)
  $ids = @($people[0].id|ForEach-Object {[int]$_})
  if ($ids.Count -ne 320) { throw "fixture_people_count:$($ids.Count)" }
  $step = 'create_relationships'
  $relationshipBody = @($ids|ForEach-Object { @{tipo='OUTRO';relacao_a_para_b='Pessoa relacionada';relacao_b_para_a='Pessoa relacionada';confirmado=$true;pessoa_a_id=$_;pessoa_b_id=$ownerId;usuario_id=$ownerId} })
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas_relacionamentos" -Headers $ownerHeaders -ContentType 'application/json' -Body ($relationshipBody|ConvertTo-Json -Depth 10) -UseBasicParsing|Out-Null
  $idList = $ids -join ','
  $state = [ordered]@{run=$run;owner_email=$ownerEmail;owner_id=$ownerId;person_ids=$ids;owner_jwt=$ownerJwt;people_url="$base/rest/v1/pessoas?select=id,nome,sobrenome,tipo,falecido&id=in.($idList)";relationships_url="$base/rest/v1/pessoas_relacionamentos?select=id,pessoa_a_id,pessoa_b_id,tipo&or=(pessoa_a_id.eq.$ownerId,pessoa_b_id.eq.$ownerId)";policy_before=(PolicySnapshot);stats_before=(StatsSnapshot);plan_before=(PlanSnapshot $ownerId $ids);benchmark_before=$null;benchmark_after=$null;cleanup='pending'}
  $state.benchmark_before = RunBenchmark $state
  $state | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath $StatePath -Encoding UTF8
  [ordered]@{phase='baseline';run=$run;owner_id=$ownerId;people_count=$ids.Count;benchmark=$state.benchmark_before;state_path=$StatePath}
} elseif ($Phase -eq 'after') {
  $state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
  $state.benchmark_after = RunBenchmark $state
  $state | Add-Member -NotePropertyName stats_after -NotePropertyValue (StatsSnapshot) -Force
  $state | Add-Member -NotePropertyName plan_after -NotePropertyValue (PlanSnapshot ([int]$state.owner_id) @($state.person_ids|ForEach-Object {[int]$_})) -Force
  $state | Add-Member -NotePropertyName policy_after -NotePropertyValue (PolicySnapshot) -Force
  $state | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath $StatePath -Encoding UTF8
  [ordered]@{phase='after';run=$state.run;benchmark=$state.benchmark_after;state_path=$StatePath}
} elseif ($Phase -eq 'cleanup-orphans') {
  $owners = @(Sql "select id,email from public.pessoas where email like 'r221.index.owner.%@example.invalid'")
  foreach ($ownerRow in $owners) {
    Sql "delete from public.pessoas_relacionamentos where usuario_id=$($ownerRow.id) or pessoa_a_id in (select id from public.pessoas where nome like 'R221 Synthetic Person %') or pessoa_b_id in (select id from public.pessoas where nome like 'R221 Synthetic Person %'); delete from public.pessoas where nome like 'R221 Synthetic Person %';"|Out-Null
    Sql "delete from public.auth_identity_migration_events where pessoa_id=$($ownerRow.id);"|Out-Null
    $users = @(Sql "select id from auth.users where email='$($ownerRow.email)'")
    foreach ($user in $users) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($user.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null } catch {} }
    Sql "delete from public.pessoas where id=$($ownerRow.id);"|Out-Null
  }
  [ordered]@{phase='cleanup-orphans';owners_cleaned=$owners.Count}
} elseif ($Phase -eq 'cleanup') {
  $state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
  $ids = @($state.person_ids|ForEach-Object {[int]$_})
  $idList = $ids -join ','
  Sql "delete from public.pessoas_relacionamentos where pessoa_a_id in ($idList) and pessoa_b_id=$($state.owner_id); delete from public.pessoas where id in ($idList); delete from public.auth_identity_migration_events where pessoa_id=$($state.owner_id);"|Out-Null
  $users = @(Sql "select id from auth.users where email='$($state.owner_email)'")
  foreach ($user in $users) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($user.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null } catch {} }
  $state.cleanup='fixture relationships, people and Auth identity removed'
  $state | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath $StatePath -Encoding UTF8
  [ordered]@{phase='cleanup';run=$state.run;cleanup=$state.cleanup;state_path=$StatePath}
}
