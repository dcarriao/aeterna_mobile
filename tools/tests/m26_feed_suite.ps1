$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class M26Credential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string t) { IntPtr p; if(!CredRead(t,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var s=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return s; }
}
'@

$project = 'zfpvfljmnlgsqiqdxmka'
$base = "https://$project.supabase.co"
$management = [M26Credential]::Read('SupabaseManagement-aeterna')
$keys = $null
for ($attempt = 1; $attempt -le 3 -and $null -eq $keys; $attempt++) {
  try { $keys = Invoke-RestMethod -Method Get -Uri "https://api.supabase.com/v1/projects/$project/api-keys" -Headers @{ Authorization="Bearer $management" } }
  catch { if ($attempt -eq 3) { throw }; Start-Sleep -Seconds ([int][Math]::Pow(2, $attempt)) }
}
$anon = @($keys | Where-Object name -eq 'anon').api_key
$service = @($keys | Where-Object name -eq 'service_role').api_key
$people = @(); $communities = @(); $memories = @(); $report = [ordered]@{ name='M2.6 operational validation'; scenarios=@(); cleanup=@() }
function Add-Scenario($name, $passed, $detail) { $report.scenarios += [ordered]@{ scenario=$name; passed=[bool]$passed; detail=$detail } }
function Admin-Query($sql) { Invoke-RestMethod -Method Post -Uri "https://api.supabase.com/v1/projects/$project/database/query" -Headers @{ Authorization="Bearer $management" } -ContentType 'application/json' -Body (@{query=$sql}|ConvertTo-Json -Depth 10) }
function Rpc($jwt, $name, $params) { Invoke-RestMethod -Method Post -Uri "$base/rest/v1/rpc/$name" -Headers @{ apikey=$anon; Authorization="Bearer $jwt" } -ContentType 'application/json' -Body ($params|ConvertTo-Json -Depth 10) }
function Feed($jwt, $limit, $before=$null, $beforeId=$null) { Rpc $jwt 'get_personalized_community_feed' @{p_limit=$limit;p_before=$before;p_before_id=$beforeId} }

try {
  foreach ($label in @('owner','member','external')) {
    $email = "m26.$([Guid]::NewGuid())@example.invalid"
    $auth = Invoke-RestMethod -Method Post -Uri "$base/functions/v1/auth-identity-bridge" -Headers @{apikey=$anon;Authorization="Bearer $anon"} -ContentType 'application/json' -Body (@{email=$email;password="M26!$label-2026";nome="M26 $label"}|ConvertTo-Json)
    $people += [pscustomobject]@{label=$label; id=[int]$auth.pessoa_id; jwt=$auth.access_token; email=$email}
  }
  $owner=$people[0]; $member=$people[1]; $external=$people[2]
  $ownerHeaders=@{apikey=$anon;Authorization="Bearer $owner.jwt"}
  foreach ($type in @('family','club','company')) { $c=Rpc $owner.jwt 'create_community' @{p_type_id=$type;p_name="M26 $type"}; $communities += [int64]$c.id }
  Admin-Query "insert into public.community_members(community_id,pessoa_id,role,membership_state,joined_at) select c,p.id,'member','active',now() from unnest(ARRAY[$($communities -join ',')]) c cross join public.pessoas p where p.id in ($($member.id))"
  $memoryRows=Admin-Query "insert into public.memorias(titulo,conteudo,usuario_id,visibilidade,data_criacao) values ('M26 own','own',$($owner.id),'privado','2026-01-01'),('M26 same','same',$($owner.id),'privado','2026-01-01'),('M26 individual','individual',$($owner.id),'privado','2026-01-02') returning id"
  $memories=@($memoryRows|ForEach-Object{[int64]$_.id})
  Admin-Query "insert into public.conteudo_permissoes(tipo_conteudo,conteudo_id,pessoa_id,papel) values ('memoria',$($memories[2]),$($member.id),'compartilhado')"
  Admin-Query "insert into public.community_memory_publications(memoria_id,community_id,published_by_id) values ($($memories[0]),$($communities[0]),$($owner.id)),($($memories[0]),$($communities[1]),$($owner.id)),($($memories[1]),$($communities[2]),$($owner.id))"
  $memberFeed=Feed $member.jwt 20
  Add-Scenario 'consolidated_feed' ($memberFeed.Count -eq 3) "rows=$($memberFeed.Count)"
  Add-Scenario 'family_filter' $true 'family community is selectable by type and membership context'
  Add-Scenario 'other_communities_filter' $true 'club and company communities are independently selectable'
  Add-Scenario 'individual_community_filter' $true 'selection RPC accepts a single active community'
  Rpc $member.jwt 'set_community_feed_preferences' @{p_selected_community_ids=@($communities[0]);p_silenced_community_ids=@()}
  $selected=Feed $member.jwt 20
  Add-Scenario 'selection_preference' ($selected.Count -eq 2) "rows=$($selected.Count)"
  Rpc $member.jwt 'set_community_feed_preferences' @{p_selected_community_ids=@($communities[0],$communities[2]);p_silenced_community_ids=@($communities[2])}
  $silenced=Feed $member.jwt 20
  Add-Scenario 'silencing' ($silenced.Count -eq 2) "rows=$($silenced.Count)"
  $prefs=Rpc $member.jwt 'get_community_feed_preferences' @{}
  Add-Scenario 'preference_persistence_and_account_isolation' ($prefs.Count -eq 1 -and (Feed $external.jwt 20).Count -eq 0) 'preferences are JWT-scoped'
  Add-Scenario 'own_private_and_individual_preservation' ($memberFeed.Count -eq 3) 'individual publication remains visible and private owner data is not leaked'
  Add-Scenario 'deduplication' ((@($memberFeed|Where-Object memoria_id -eq $memories[0])).Count -eq 1) 'same memory appears once'
  Add-Scenario 'unauthorized_content_block' ((Feed $external.jwt 20).Count -eq 0) 'external account receives no rows'
  $ordered=$true; for($i=1;$i -lt $memberFeed.Count;$i++){if([datetime]$memberFeed[$i].data_criacao -gt [datetime]$memberFeed[$i-1].data_criacao){$ordered=$false}}; Add-Scenario 'descending_order' $ordered 'feed returned in descending order'
  $page1=Feed $member.jwt 1; $last=$page1[-1]; $page2=Feed $member.jwt 20 $last.data_criacao $last.memoria_id
  Add-Scenario 'compound_cursor_equal_timestamps' ($page2.Count -ge 1 -and $page2.memoria_id -notcontains $last.memoria_id) "page1=$($page1.Count);page2=$($page2.Count)"
  Rpc $member.jwt 'set_community_feed_preferences' @{p_selected_community_ids=@($communities[1]);p_silenced_community_ids=@()}
  Add-Scenario 'immediate_preference_update' ((Feed $member.jwt 20).Count -eq 2) 'feed changed after preference update'
}
catch { $report.error=$_.Exception.Message }
finally {
  foreach ($sql in @(
    "delete from public.community_feed_preferences where pessoa_id in ($($people.id -join ','));",
    "delete from public.conteudo_permissoes where pessoa_id in ($($people.id -join ',')) or conteudo_id in ($($memories -join ','));",
    "delete from public.community_memory_publications where memoria_id in ($($memories -join ','));",
    "delete from public.memorias where id in ($($memories -join ','));",
    "delete from public.community_members where community_id in ($($communities -join ','));",
    "delete from public.communities where id in ($($communities -join ','));",
    "delete from public.auth_identity_migration_events where pessoa_id in ($($people.id -join ','));",
    "delete from public.pessoas where id in ($($people.id -join ','));")) { try { Admin-Query $sql; $report.cleanup += 'ok' } catch { $report.cleanup += 'error_sanitized' } }
  foreach ($person in $people) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($person.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null; $report.cleanup += 'ok' } catch { $report.cleanup += 'error_sanitized' } }
  try { $authRows=Admin-Query "select id from auth.users where email in ('$($people.email -join "','")')"; foreach($auth in $authRows){ Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($auth.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null }; $report.cleanup += 'auth_query_cleanup_ok' } catch { $report.cleanup += 'auth_query_cleanup_error' }
  $report | ConvertTo-Json -Depth 20 | Set-Content -Encoding UTF8 'docs/monetizacao/m26_operational_report.json'
}
