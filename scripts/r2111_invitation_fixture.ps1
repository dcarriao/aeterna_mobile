$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R2111FixtureCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string t) { IntPtr p; if(!CredRead(t,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management=[R2111FixtureCredential]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}
$anon=($keys|Where-Object name -eq 'anon').api_key;$service=($keys|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co';$run=[guid]::NewGuid().ToString('N')
$owner=$null;$recipient=$null;$requester=$null;$legacy=$null;$people=@();$inviteIds=@();$results=[System.Collections.Generic.List[object]]::new();$step='start'

function Json($method,$uri,$headers,$body) { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 40) }
function Rpc($jwt,$name,$params) {
  try { return Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
  catch { $response=$_.Exception.Response; if($response){$reader=New-Object IO.StreamReader($response.GetResponseStream());$body=$reader.ReadToEnd(); if([string]::IsNullOrWhiteSpace($body)){$body=$_.ErrorDetails.Message};throw "rpc_${name}_$([int]$response.StatusCode):$body"}; throw }
}
function Sql($query) { Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' -Headers @{Authorization="Bearer $management"} -ContentType 'application/json' -Body (@{query=$query}|ConvertTo-Json -Depth 40) }
function Check($name,$passed,$detail) { $results.Add([ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}) }

try {
  $step='create_sessions'
  $owner=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r2111.owner.$run@example.invalid";password="R2111!$run";nome='R2111 Owner';sobrenome='Synthetic'}
  $recipient=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r2111.recipient.$run@example.invalid";password="R2111!$run";nome='R2111 Recipient';sobrenome='Synthetic'}
  $requester=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r2111.requester.$run@example.invalid";password="R2111!$run";nome='R2111 Requester';sobrenome='Synthetic'}
  $legacyEmail="r2111.legacy.$run@example.invalid";$legacyPassword="R2111Legacy!$run";$legacySalt="r2111-salt-$run";$sha=[Security.Cryptography.SHA256]::Create();$legacyHash=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($legacyPassword+$legacySalt))).Replace('-','').ToLower());$sha.Dispose()
  $legacyRows=Sql "insert into public.pessoas(nome,sobrenome,email,tipo,situacao,falecido,senha_hash,salt) values('R2111 Legacy','Synthetic','$legacyEmail','humano','ativo',false,'$legacyHash','$legacySalt') returning id;";$legacyPid=[int]$legacyRows[0].id
  $legacy=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$legacyEmail;password=$legacyPassword;nome='R2111 Legacy';sobrenome='Synthetic'}
  $ownerPid=[int]$owner.pessoa_id;$recipientPid=[int]$recipient.pessoa_id;$requesterPid=[int]$requester.pessoa_id
  $headers=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}
  $pending=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $headers -ContentType 'application/json' -Body (@{nome="R2111 Pending $run";tipo='humano';situacao='pendente';falecido=$false;criado_por_id=$ownerPid}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $people += [int]$pending.id

  $step='active_account_invite'
  $activeInvite=Rpc $owner.access_token 'criar_convite_familiar_transacional' @{p_email_destino="r2111.recipient.$run@example.invalid";p_pessoa_id=$null;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null}
  $inviteIds += [int]$activeInvite.id
  $activeToken=([string]$activeInvite.link_mobile -replace '^.*token=','')
  Check 'active_invite_has_mobile_link_without_exposing_token_in_fixture' (([string]$activeInvite.link_mobile).StartsWith('aeterna://convite?token=') -and -not ([string]$activeInvite.link_mobile).Contains($run)) 'mobile_link_present;token_sanitized'
  $resolved=Rpc $recipient.access_token 'resolver_convite_familiar_autenticado' @{p_token=$activeToken}
  Check 'recipient_resolves_specific_invite' ($resolved.convite_id -eq $activeInvite.id -and $resolved.can_accept -eq $true -and -not ($resolved.PSObject.Properties.Name -contains 'conteudo_id_alvo')) "status=$($resolved.status);convite_id=$($resolved.convite_id)"
  $listed=Rpc $owner.access_token 'listar_convites_familiares_autenticado' @{}
  Check 'listing_does_not_return_raw_tokens' (@($listed|Where-Object {$_.id -eq $activeInvite.id -and $null -eq $_.token}).Count -eq 1) 'token=null'
  $wrong=$false
  try { Rpc $requester.access_token 'resolver_convite_familiar_autenticado' @{p_token=$activeToken}|Out-Null } catch { $wrong=$true }
  Check 'wrong_recipient_cannot_resolve' $wrong 'generic recipient rejection'
  $anonymous=$false
  try { Json 'Post' "$base/rest/v1/rpc/resolver_convite_familiar_autenticado" @{apikey=$anon;Authorization="Bearer $anon"} @{p_token=$activeInvite.token}|Out-Null } catch { $anonymous=$true }
  Check 'anonymous_resolution_denied' $anonymous 'authenticated grant only'
  $accepted=Rpc $recipient.access_token 'aceitar_convite_familiar_transacional' @{p_convite_id=$activeInvite.id}
  $acceptedAgain=Rpc $recipient.access_token 'aceitar_convite_familiar_transacional' @{p_convite_id=$activeInvite.id}
  Check 'explicit_accept_and_idempotent_retry' ($accepted.status -eq 'aceito' -and $acceptedAgain.already_accepted -eq $true) 'first=aceito;retry=already_accepted'

  $legacyInvite=Rpc $owner.access_token 'criar_convite_familiar_transacional' @{p_email_destino=$legacyEmail;p_pessoa_id=$null;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null};$inviteIds += [int]$legacyInvite.id;$legacyToken=([string]$legacyInvite.link_mobile -replace '^.*token=','')
  $legacyResolved=Rpc $legacy.access_token 'resolver_convite_familiar_autenticado' @{p_token=$legacyToken};$legacyAccepted=Rpc $legacy.access_token 'aceitar_convite_familiar_transacional' @{p_convite_id=$legacyInvite.id}
  Check 'legacy_account_resolves_and_accepts' ($legacyResolved.can_accept -eq $true -and $legacyAccepted.status -eq 'aceito') "legacy_pessoa=$legacyPid"

  $step='manual_whatsapp_identity_confirmation'
  $manual=Rpc $owner.access_token 'criar_convite_familiar_transacional' @{p_email_destino=$null;p_pessoa_id=[int]$pending.id;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null}
  $inviteIds += [int]$manual.id
  $manualToken=([string]$manual.link_mobile -replace '^.*token=','')
  Check 'manual_invite_without_email' ($manual.canal -eq 'whatsapp' -and ([string]$manual.link_mobile).StartsWith('aeterna://convite?token=')) 'canal=whatsapp;email_absent'
  $pendingResolution=Rpc $requester.access_token 'resolver_convite_familiar_autenticado' @{p_token=$manualToken}
  Check 'manual_token_requires_identity_confirmation' ($pendingResolution.status -eq 'identidade_pendente' -and $pendingResolution.can_accept -eq $false) 'no automatic identity link'
  $request=Rpc $requester.access_token 'solicitar_confirmacao_identidade_convite' @{p_convite_id=$manual.id}
  $requestList=@(Rpc $owner.access_token 'listar_confirmacoes_identidade_convite')
  Check 'responsible_sees_specific_confirmation_request' (@($requestList|Where-Object {$_.id -eq $request.solicitacao_id}).Count -eq 1) 'request_visible_only_to_responsible'
  $confirmed=Rpc $owner.access_token 'confirmar_identidade_convite' @{p_solicitacao_id=$request.solicitacao_id}
  $pendingResolutionAfter=Rpc $requester.access_token 'resolver_convite_familiar_autenticado' @{p_token=$manualToken}
  Check 'explicit_confirmation_links_canonical_person' ($confirmed.estado -eq 'confirmada' -and $confirmed.pessoa_id -eq $pending.id -and $pendingResolutionAfter.can_accept -eq $true) "pessoa_id=$($confirmed.pessoa_id)"
  $manualAccepted=Rpc $requester.access_token 'aceitar_convite_familiar_transacional' @{p_convite_id=$manual.id}
  Check 'manual_invite_accept_is_explicit' ($manualAccepted.status -eq 'aceito') 'confirmation and acceptance are separate'

  $step='invalid_expired_revoked'
  $expired=Rpc $owner.access_token 'criar_convite_familiar_transacional' @{p_email_destino="r2111.expired.$run@example.invalid";p_pessoa_id=$null;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null};$inviteIds += [int]$expired.id
  $expiredToken=([string]$expired.link_mobile -replace '^.*token=','')
  Sql "update public.convites_familiares set expira_em=now()-interval '1 minute' where id=$($expired.id);"|Out-Null
  $expiredRejected=$false;try{Rpc $recipient.access_token 'resolver_convite_familiar_autenticado' @{p_token=$expiredToken}|Out-Null}catch{$expiredRejected=$true}
  Check 'expired_token_rejected' $expiredRejected 'stable expiration error'
  $revoked=Rpc $owner.access_token 'criar_convite_familiar_transacional' @{p_email_destino="r2111.revoked.$run@example.invalid";p_pessoa_id=$null;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null};$inviteIds += [int]$revoked.id
  $revokedToken=([string]$revoked.link_mobile -replace '^.*token=','')
  $revocation=Rpc $owner.access_token 'revogar_convite_familiar_transacional' @{p_convite_id=$revoked.id}
  $revokedRejected=$false;try{Rpc $recipient.access_token 'resolver_convite_familiar_autenticado' @{p_token=$revokedToken}|Out-Null}catch{$revokedRejected=$true}
  Check 'revoked_token_rejected' ($revokedRejected -and $revocation.status -eq 'revogado') 'stable revocation error'
  $invalidRejected=$false;try{Rpc $recipient.access_token 'resolver_convite_familiar_autenticado' @{p_token="invalid-$run"}|Out-Null}catch{$invalidRejected=$true}
  Check 'invalid_token_rejected_without_enumeration' $invalidRejected 'generic not found'

  $report=[ordered]@{run=$run;results=$results;cleanup='pending'}
} catch {
  $detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message}
  $report=[ordered]@{run=$run;results=$results;error="step=$step;$detail";cleanup='pending'}
} finally {
  try {
    $ids=($people + @($ownerPid,$recipientPid,$requesterPid,$legacyPid)) -join ','
    Sql "delete from public.vinculos_familiares where usuario_id in($ids) or vinculado_usuario_id in($ids); delete from public.convites_familiares_confirmacoes where convite_id in($($inviteIds -join ',')); delete from public.convites_familiares where id in($($inviteIds -join ',')); delete from public.auth_identity_migration_events where pessoa_id in($ids); delete from public.pessoas where id in($ids);"|Out-Null
    foreach($u in @($owner,$recipient,$requester,$legacy)){if($u.auth_user_id){try{Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($u.auth_user_id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}catch{}}}
    $report.cleanup='synthetic invitations, confirmation requests, people and Auth identities removed'
  } catch {$report.cleanup='cleanup_error_sanitized'}
}
$report|ConvertTo-Json -Depth 30
if(@($results|Where-Object {-not $_.passed}).Count -gt 0){throw 'r2111_invitation_fixture_failed'}
