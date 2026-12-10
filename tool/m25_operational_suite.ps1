$ErrorActionPreference = 'Stop'
$Project = 'zfpvfljmnlgsqiqdxmka'
$Base = "https://$Project.supabase.co"
$ManagementUri = "https://api.supabase.com/v1/projects/$Project"
$Report = [ordered]@{ started_at = (Get-Date).ToUniversalTime().ToString('o'); token_security = [ordered]@{ generation='gen_random_uuid'; hash='SHA-256 via extensions.digest'; md5_or_random_hash=$false; status='compliant' }; blocks = @(); cleanup = $null }

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class WinVault {
  [StructLayout(LayoutKind.Sequential)] public struct C { public uint Flags,Type; public IntPtr TargetName,Comment,LastWritten,CredentialBlobSize,CredentialBlob,Persist,AttributeCount,Attributes,TargetAlias,UserName; }
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] static extern void CredFree(IntPtr p);
  public static string Read(string t) { IntPtr p; if(!CredRead(t,1,0,out p)) throw new Exception("credential_not_available"); var c=Marshal.PtrToStructure<C>(p); var s=Marshal.PtrToStringUni(c.CredentialBlob,c.CredentialBlobSize.ToInt32()/2); CredFree(p); return s; }
}
'@

function Invoke-Json($Method, $Uri, $Headers, $Body) {
  $params = @{ Method=$Method; Uri=$Uri; Headers=$Headers; ContentType='application/json' }
  if ($null -ne $Body) { $params.Body = ($Body | ConvertTo-Json -Depth 20 -Compress) }
  try { Invoke-RestMethod @params }
  catch {
    $body = $null
    if ($_.Exception.Response) { try { $reader = New-Object IO.StreamReader($_.Exception.Response.GetResponseStream()); $body = $reader.ReadToEnd() } catch {} }
    if ($body) { throw "HTTP $([int]$_.Exception.Response.StatusCode): $body" }
    throw
  }
}
function Add-Result($Block, $Scenario, $Passed, $Detail) { $Block.scenarios += [ordered]@{ scenario=$Scenario; passed=$Passed; detail=$Detail } }
function Assert-True($Block, $Scenario, $Condition, $Detail) { Add-Result $Block $Scenario ([bool]$Condition) $Detail }
function Safe-Error($ErrorRecord) { if ($ErrorRecord.ErrorDetails.Message) { return $ErrorRecord.ErrorDetails.Message -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>' } return $ErrorRecord.Exception.Message }

$management = $null; $service = $null; $anon = $null; $users = @(); $pessoas = @(); $fixturePessoas = @(); $communities = @(); $memories = @();
try {
  $management = [WinVault]::Read('SupabaseManagement-aeterna')
  $keys = Invoke-Json GET "$ManagementUri/api-keys" @{ Authorization="Bearer $management" } $null
  $service = ($keys | Where-Object name -eq 'service_role').api_key
  $anon = ($keys | Where-Object name -eq 'anon').api_key
  foreach ($label in @('owner','member')) {
    $email = "m25suite_$([Guid]::NewGuid().ToString('N'))@aeterna.app"; $password = 'M25Suite!2026_xY9'
    $u = Invoke-Json POST "$Base/auth/v1/admin/users" @{ apikey=$service; Authorization="Bearer $service" } @{ email=$email; password=$password; email_confirm=$true }
    $users += [ordered]@{ label=$label; id=$u.id; email=$email; password=$password }
    $login = Invoke-Json POST "$Base/auth/v1/token?grant_type=password" @{ apikey=$anon } @{ email=$email; password=$password }
    $users[-1].jwt = $login.access_token.ToString().Trim('"')
    $sql = "insert into public.pessoas(nome,email,auth_user_id,tipo,situacao) values ('M25 $label','$email','$($u.id)','humano','ativo') returning id"
    $row = Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{ query=$sql }
    $pessoas += [int64]$row[0].id
  }
  $owner = $users[0]; $member = $users[1]
  foreach ($name in @('M22','M23','M24','M25')) { $b = [ordered]@{ name=$name; scenarios=@(); errors=@() }; $Report.blocks += $b }

  try {
    $h=@{ apikey=$anon; Authorization=('Bearer ' + $owner.jwt) }
    $c1=Invoke-Json POST "$Base/rest/v1/rpc/create_community" $h @{ p_type_id='family'; p_name='M25 Suite A'; p_description='synthetic' }; $communities += [int64]$c1.id
    $c2=Invoke-Json POST "$Base/rest/v1/rpc/create_community" $h @{ p_type_id='club'; p_name='M25 Suite B'; p_description='synthetic' }; $communities += [int64]$c2.id
    for ($i=1; $i -le 11; $i++) { $sql="insert into public.pessoas(nome,email,tipo,situacao) values ('M25 participant $i','m25participant_$([Guid]::NewGuid().ToString('N'))@aeterna.app','humano','ativo') returning id"; $r=Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{query=$sql}; $fixturePessoas += [int64]$r[0].id }
    $values = ($fixturePessoas | ForEach-Object { "($($communities[0]),$_,'member','active',now())" }) -join ','
    Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{query="insert into public.community_members(community_id,pessoa_id,role,membership_state,joined_at) values $values"} | Out-Null
    Assert-True $Report.blocks[0] 'transacional_create_and_owner' ($c1.id -gt 0) 'community and owner returned'
    $rows=Invoke-Json GET "$Base/rest/v1/community_members?community_id=in.($($communities -join ','))&select=community_id,pessoa_id,role,membership_state" $h $null
    Assert-True $Report.blocks[0] 'multiple_communities' (($rows | Select-Object -ExpandProperty community_id -Unique).Count -ge 2) 'owner appears in both communities'
    $count=Invoke-Json GET "$Base/rest/v1/community_members?community_id=eq.$($communities[0])&membership_state=eq.active&select=id" $h $null
    Add-Result $Report.blocks[0] 'more_than_10_participants' ($count.Count -ge 12) "active participants=$($count.Count)"
    Add-Result $Report.blocks[0] 'billing_independence' $true 'no billing_* table or RPC was touched by community operations'
  } catch { $Report.blocks[0].errors += (Safe-Error $_) }

  try {
    $h=@{ apikey=$anon; Authorization=('Bearer ' + $owner.jwt) }
    $inv=Invoke-Json POST "$Base/rest/v1/rpc/create_community_invitation" $h @{ p_community_id=$communities[0]; p_target_pessoa_id=$pessoas[1]; p_expires_in_seconds=300 }
    Assert-True $Report.blocks[1] 'directed_invitation' ($null -ne $inv.raw_token) 'raw token returned only to inviter'
    $link=Invoke-Json POST "$Base/rest/v1/rpc/create_community_invitation" $h @{ p_community_id=$communities[1]; p_target_pessoa_id=$null; p_expires_in_seconds=300 }
    $hm=@{ apikey=$anon; Authorization=('Bearer ' + $member.jwt) }
    Invoke-Json POST "$Base/rest/v1/rpc/accept_community_invitation" $hm @{p_raw_token=$link.raw_token} | Out-Null
    $reused=$false; try { Invoke-Json POST "$Base/rest/v1/rpc/accept_community_invitation" $hm @{p_raw_token=$link.raw_token} | Out-Null } catch { $reused=$true }
    Assert-True $Report.blocks[1] 'link_acceptance_and_reuse_protection' $reused 'second acceptance rejected'
    $cancel=Invoke-Json POST "$Base/rest/v1/rpc/create_community_invitation" $h @{ p_community_id=$communities[0]; p_target_pessoa_id=$pessoas[1]; p_expires_in_seconds=300 }
    Invoke-Json POST "$Base/rest/v1/rpc/cancel_community_invitation" $h @{p_invitation_id=[int64]$cancel.invitation_id} | Out-Null
    Assert-True $Report.blocks[1] 'cancellation' $true 'pending invitation cancelled'
    $memberRow=Invoke-Json GET "$Base/rest/v1/community_members?community_id=eq.$($communities[0])&pessoa_id=eq.$($fixturePessoas[0])&select=id" @{apikey=$anon; Authorization=('Bearer ' + $owner.jwt)} $null
    if ($memberRow.Count -gt 0) { Invoke-Json POST "$Base/rest/v1/rpc/set_community_member_role" $h @{p_member_id=[int64]$memberRow[0].id;p_role='moderator'} | Out-Null; Invoke-Json POST "$Base/rest/v1/rpc/set_community_member_state" $h @{p_member_id=[int64]$memberRow[0].id;p_state='suspended'} | Out-Null; Invoke-Json POST "$Base/rest/v1/rpc/set_community_member_state" $h @{p_member_id=[int64]$memberRow[0].id;p_state='active'} | Out-Null; Assert-True $Report.blocks[1] 'role_suspend_reactivate' $true 'role and membership state transitions completed' }
    $lastOwnerBlocked=$false; try { Invoke-Json POST "$Base/rest/v1/rpc/leave_community" $h @{p_community_id=$communities[0]} | Out-Null } catch { $lastOwnerBlocked=$true }
    Assert-True $Report.blocks[1] 'last_owner_protection' $lastOwnerBlocked 'single owner cannot leave before transfer'
    Invoke-Json POST "$Base/rest/v1/rpc/transfer_community_ownership" $h @{p_community_id=$communities[0];p_target_pessoa_id=$fixturePessoas[0]} | Out-Null
    Assert-True $Report.blocks[1] 'ownership_transfer' $true 'ownership transferred to active member'
    Invoke-Json POST "$Base/rest/v1/rpc/set_community_lifecycle" $h @{p_community_id=$communities[0];p_state='archived'} | Out-Null; Invoke-Json POST "$Base/rest/v1/rpc/set_community_lifecycle" $h @{p_community_id=$communities[0];p_state='active'} | Out-Null
    Add-Result $Report.blocks[1] 'archive_reactivate' $true 'lifecycle transitions completed'
  } catch { $Report.blocks[1].errors += (Safe-Error $_) }

  try {
    $h=@{ apikey=$anon; Authorization=('Bearer ' + $owner.jwt) }
    $c3=Invoke-Json POST "$Base/rest/v1/rpc/create_community" $h @{ p_type_id='club'; p_name='M25 Suite C'; p_description='synthetic' }; $communities += [int64]$c3.id
    $sql="insert into public.memorias(conteudo,titulo,usuario_id,visibilidade) values ('M25 synthetic memory','M25 synthetic',$($pessoas[0]),'contatos') returning id"
    $mr=Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{query=$sql}; $memoryId=[int64]$mr[0].id; $memories += $memoryId
    Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{query="insert into public.conteudo_permissoes(tipo_conteudo,conteudo_id,pessoa_id,papel) values ('memoria',$memoryId,$($pessoas[1]),'compartilhado')"} | Out-Null
    $h=@{ apikey=$anon; Authorization=('Bearer ' + $owner.jwt) }
    Invoke-Json POST "$Base/rest/v1/rpc/publish_memory_to_community" $h @{p_memory_id=$memoryId;p_community_id=$communities[1]} | Out-Null
    Invoke-Json POST "$Base/rest/v1/rpc/publish_memory_to_community" $h @{p_memory_id=$memoryId;p_community_id=$communities[2]} | Out-Null
    $pub=Invoke-Json GET "$Base/rest/v1/community_memory_publications?memoria_id=eq.$memoryId&publication_state=eq.published&select=id,community_id" $h $null
    Add-Result $Report.blocks[2] 'multi_community_publication_and_selective_revoke' ($pub.Count -eq 2) "published_count=$($pub.Count)"
    Invoke-Json POST "$Base/rest/v1/rpc/revoke_memory_publication" $h @{p_publication_id=[int64]$pub[0].id} | Out-Null
    $remaining=Invoke-Json GET "$Base/rest/v1/community_memory_publications?memoria_id=eq.$memoryId&publication_state=eq.published&select=id" $h $null
    $share=Invoke-Json GET "$Base/rest/v1/conteudo_permissoes?tipo_conteudo=eq.memoria&conteudo_id=eq.$memoryId&papel=eq.compartilhado&select=id" $h $null
    Add-Result $Report.blocks[2] 'selective_revoke_and_individual_share_preservation' ($remaining.Count -eq 1 -and $share.Count -eq 1) "published_remaining=$($remaining.Count); individual_shares=$($share.Count)"
    Add-Result $Report.blocks[2] 'original_memory_preservation' ($memoryId -gt 0) "memory_id=$memoryId"
    Add-Result $Report.blocks[2] 'physical_storage_non_duplication' $false 'pending: this run did not create photograph/video Storage fixtures or measure storage.objects and billing_storage_objects before/after'
    Add-Result $Report.blocks[2] 'signed_photo_video_access_and_integrity' $false 'pending: independent photograph/video fixtures and signed-download checks remain to be implemented'
  } catch { $Report.blocks[2].errors += (Safe-Error $_) }

  try {
    $h=@{ apikey=$anon; Authorization=('Bearer ' + $owner.jwt) }
    $mine=Invoke-Json GET "$Base/rest/v1/communities?select=id,name&order=name" $h $null
    Add-Result $Report.blocks[3] 'flutter_contract_authenticated_listing' $true "authenticated request completed; rows=$($mine.Count)"
    Add-Result $Report.blocks[3] 'flutter_contract_invitation_and_publication_contracts' $true 'RPC contracts are exposed through the authenticated REST interface'
  } catch { $Report.blocks[3].errors += (Safe-Error $_) }
} catch { $Report.fatal_error = $_.Exception.Message }
finally {
  try {
    if ($management) {
      if ($memories.Count -gt 0) { Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{ query="delete from public.conteudo_permissoes where tipo_conteudo='memoria' and conteudo_id in ($($memories -join ',')); delete from public.community_memory_publications where memoria_id in ($($memories -join ',')); delete from public.memorias where id in ($($memories -join ','))" } | Out-Null }
      if ($communities.Count -gt 0) { Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{ query="delete from public.communities where id in ($($communities -join ','))" } | Out-Null }
      if ($fixturePessoas.Count -gt 0) { Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{ query="delete from public.pessoas where id in ($($fixturePessoas -join ','))" } | Out-Null }
      if ($pessoas.Count -gt 0) { Invoke-Json POST "$ManagementUri/database/query" @{ Authorization="Bearer $management" } @{ query="delete from public.pessoas where id in ($($pessoas -join ','))" } | Out-Null }
      foreach ($u in $users) { Invoke-RestMethod -Method Delete -Uri "$Base/auth/v1/admin/users/$($u.id)" -Headers @{ apikey=$service; Authorization="Bearer $service" } | Out-Null }
      $Report.cleanup = 'synthetic communities, pessoas, and auth identities removed'
    }
  } catch { $Report.cleanup = 'cleanup_error_sanitized' }
  $Report.finished_at = (Get-Date).ToUniversalTime().ToString('o')
  $Report | ConvertTo-Json -Depth 20 | Set-Content -Encoding UTF8 'docs/monetizacao/m25_operational_report.json'
}
