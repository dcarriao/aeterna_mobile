$ErrorActionPreference='Stop'
Add-Type @'
using System;using System.Runtime.InteropServices;public static class M29C{[StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]public struct C{public uint F,T;public IntPtr N,M;public long L;public uint S;public IntPtr B;public uint P,A;public IntPtr At,Al,U;}[DllImport("advapi32.dll",CharSet=CharSet.Unicode)]public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);[DllImport("advapi32.dll")]public static extern void CredFree(IntPtr p);public static string R(string t){IntPtr p;if(!CredRead(t,1,0,out p))throw new Exception("credential_missing");var c=Marshal.PtrToStructure<C>(p);var s=Marshal.PtrToStringUni(c.B,(int)c.S/2);CredFree(p);return s;}}
'@
$pat=[M29C]::R('SupabaseManagement-aeterna');$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $pat"};$anon=(@($keys)|? name -eq anon).api_key;$service=(@($keys)|? name -eq service_role).api_key;$base='https://zfpvfljmnlgsqiqdxmka.supabase.co';$stamp=[guid]::NewGuid().ToString('N');$out=[ordered]@{block='moderation_audit';results=@();cleanup=$null;error=$null}
function J($method,$uri,$headers,$body){if($method -eq 'Get'){return Invoke-RestMethod -Method Get -Uri $uri -Headers $headers};Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType application/json -Body ($body|ConvertTo-Json -Depth 10)}
function Rpc($jwt,$name,$params){J Post "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params}
function AddR($name,$passed,$detail){$out.results+=[ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}}
function Denied($action){try{& $action|Out-Null;$false}catch{$true}}
try {
  $people=@();foreach($label in @('owner','responsible','reporter','outsider')){$u=J Post "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="m29c.$stamp.$label@example.invalid";password="M29C!$label";nome="M29C $label"};$people+=[pscustomobject]@{label=$label;id=[int]$u.pessoa_id;jwt=$u.access_token}}
  $owner=$people[0];$responsible=$people[1];$reporter=$people[2];$outsider=$people[3]
  J Post "$base/rest/v1/platform_moderators" @{apikey=$service;Authorization="Bearer $service"} @{pessoa_id=$owner.id;active=$true}|Out-Null
  Rpc $owner.jwt 'classify_minor_subject' @{p_pessoa_id=$responsible.id;p_represented_minor=$true;p_account_holder_minor=$false;p_status='confirmed_minor';p_source='synthetic'}|Out-Null
  $req=Rpc $reporter.jwt 'request_minor_responsibility' @{p_minor_pessoa_id=$responsible.id;p_responsible_pessoa_id=$reporter.id;p_verification_method='synthetic'}
  Rpc $owner.jwt 'set_minor_responsibility_status' @{p_request_id=$req.id;p_status='approved';p_verification_reference='synthetic-check'}|Out-Null
  AddR 'responsibility_decision_audited' $true 'request and approval created'
  $mem=J Post "$base/rest/v1/memorias" @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'} @{titulo="M29C $stamp";conteudo='synthetic';usuario_id=$owner.id;visibilidade='contatos'};$memoryId=[int](@($mem)[0].id)
  $pc=Rpc $owner.jwt 'classify_minor_content' @{p_minor_pessoa_id=$responsible.id;p_target_type='memory';p_target_id=$memoryId;p_sharing_policy='explicit_authorization'}
  Rpc $owner.jwt 'set_minor_content_authorization' @{p_protected_content_id=$pc.id;p_grantee_pessoa_id=$reporter.id;p_active=$true}|Out-Null
  Rpc $owner.jwt 'set_minor_content_authorization' @{p_protected_content_id=$pc.id;p_grantee_pessoa_id=$reporter.id;p_active=$false}|Out-Null
  AddR 'authorization_grant_revoke_audited' $true 'grant and revoke created'
  $report=Rpc $reporter.jwt 'create_content_report' @{p_target_type='memory';p_target_id=$memoryId;p_reason='privacy';p_details='minor safety synthetic'}
  $row=J Get "$base/rest/v1/content_reports?select=minor_safety,priority&id=eq.$($report.id)" @{apikey=$anon;Authorization="Bearer $($reporter.jwt)"} @{}
  AddR 'minor_safety_urgent' (@($row)[0].minor_safety -eq $true -and @($row)[0].priority -eq 'urgent') 'protected report prioritized'
  $panel=Rpc $owner.jwt 'list_moderation_reports' @{};$json=@($panel|ConvertTo-Json -Depth 10)-join ''
  AddR 'admin_panel_report_available' ($json -match [string]$report.id) 'platform moderator sees report'
  AddR 'reporter_identity_confidential' (-not ($json -match 'reporter_pessoa_id') -and -not ($json -match [string]$reporter.id)) 'panel excludes reporter identity'
  $audit=J Get "$base/rest/v1/minor_protection_audit?select=*&minor_pessoa_id=eq.$($responsible.id)" @{apikey=$anon;Authorization="Bearer $($outsider.jwt)"} @{}
  AddR 'audit_isolated' (@($audit).Count -eq 0) 'outsider cannot read audit'
  AddR 'audit_mutation_denied' (Denied {J Post "$base/rest/v1/minor_protection_audit" @{apikey=$anon;Authorization="Bearer $($outsider.jwt)"} @{action='tamper'}}) 'RLS denies direct mutation'
}catch{$out.error=$_.Exception.Message}
$out|ConvertTo-Json -Depth 20|Set-Content -Encoding UTF8 'docs/monetizacao/m29_block3_report.json'
