$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R219FixtureCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management=[R219FixtureCredential]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}
$anon=($keys|Where-Object name -eq 'anon').api_key
$service=($keys|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run=[guid]::NewGuid().ToString('N')
$owner=$null;$ownerPid=$null;$people=@();$inviteId=$null
$step='start'
$results=[System.Collections.Generic.List[object]]::new()

function Json($method,$uri,$headers,$body) { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 40) }
function Rpc($jwt,$name,$params) {
  try { return Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
  catch {
    $response=$_.Exception.Response
    if($response){$reader=New-Object IO.StreamReader($response.GetResponseStream());$body=$reader.ReadToEnd();throw "rpc_${name}_$([int]$response.StatusCode):$body"}
    throw
  }
}
function Sql($query) { Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' -Headers @{Authorization="Bearer $management"} -ContentType 'application/json' -Body (@{query=$query}|ConvertTo-Json -Depth 40) }
function Check($name,$passed,$detail) { $results.Add([ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}) }

try {
  $step='create_owner'
  $owner=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r219.genealogy.$run@example.invalid";password="R219!$run";nome='R219 Owner';sobrenome='Synthetic'}
  $ownerJwt=$owner.access_token
  $ownerPid=[int]$owner.pessoa_id
  $ownerHeaders=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}

  function Person($name,$type='humano',$situacao='pendente') {
    $row=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome="$name $run";tipo=$type;situacao=$situacao;falecido=$false;criado_por_id=$ownerPid}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
    $script:people += [int]$row.id
    return $row
  }

  $step='create_people'
  $parent=Person 'R219 Parent'
  $grandparent=Person 'R219 Grandparent'
  $sibling=Person 'R219 Sibling'
  $uncle=Person 'R219 Uncle'
  $cousin=Person 'R219 Cousin'
  $pet=Person 'R219 Pet' 'pet'
  $invitePerson=Person 'R219 Invitee'

  $step='load_types'
  $types=@{}
  $typeRows=Invoke-RestMethod -Method Get -Uri "$base/rest/v1/tipos_relacionamento?select=id,rotulo_a_para_b,rotulo_b_para_a&id=in.(PAI,IRMAO,FILHO,PET_DE)" -Headers $ownerHeaders
  foreach($t in $typeRows){$types[$t.id]=$t}
  function Rel($a,$b,$tipo,$inverso) {
    $t=$types[$tipo]
    $aLabel=($t.rotulo_b_para_a -replace "'", "''")
    $bLabel=($t.rotulo_a_para_b -replace "'", "''")
    Sql "insert into public.pessoas_relacionamentos(usuario_id,pessoa_a_id,pessoa_b_id,tipo,relacao_a_para_b,relacao_b_para_a,confirmado,observacoes) values($ownerPid,$a,$b,'$tipo','$aLabel','$bLabel',true,'r219 synthetic'),($ownerPid,$b,$a,'$inverso','$bLabel','$aLabel',true,'r219 synthetic');"|Out-Null
  }

  $step='create_relationships'
  Rel $ownerPid $parent.id 'PAI' 'FILHO'
  Rel $parent.id $grandparent.id 'PAI' 'FILHO'
  Rel $sibling.id $parent.id 'PAI' 'FILHO'
  Rel $parent.id $uncle.id 'IRMAO' 'IRMAO'
  Rel $uncle.id $cousin.id 'FILHO' 'PAI'
  Rel $ownerPid $pet.id 'PET_DE' 'TUTOR'

  $step='list_suggestions'
  $suggestionsRaw=Rpc $ownerJwt 'listar_sugestoes_genealogicas' @{p_pessoa_referencia_id=$ownerPid}
  $suggestions=@($suggestionsRaw)
  $typesSuggested=@($suggestions|ForEach-Object {$_.tipo_sugerido})
  Check 'suggestions_are_deterministic_and_pet_free' (($typesSuggested -contains 'AVO') -and ($typesSuggested -contains 'IRMAO') -and ($typesSuggested -contains 'TIO') -and ($typesSuggested -contains 'PRIMO') -and -not ($suggestions|Where-Object {$_.pessoa_candidata_id -eq $pet.id})) "types=$($typesSuggested -join ',')"

  $step='confirm_suggestions'
  $selected=@($suggestions|Where-Object {$_.tipo_sugerido -in @('AVO','IRMAO') }|Select-Object -First 2|ForEach-Object {[int]$_.id})
  $confirmed=Rpc $ownerJwt 'confirmar_sugestoes_genealogicas' @{p_sugestao_ids=$selected}
  $confirmedRows=@(Sql "select count(*)::int as c from public.pessoas_relacionamentos where usuario_id=$ownerPid and confirmado=true and observacoes like 'sugestao_genealogica:%';")
  Check 'collective_confirmation_is_atomic' ([int]$confirmedRows[0].c -eq 4 -and [int]$confirmed.quantidade -eq 2) "confirmed=$($confirmed|ConvertTo-Json -Compress);rows=$($confirmedRows|ConvertTo-Json -Compress)"

  $step='map'
  $map=Rpc $ownerJwt 'obter_mapa_familiar_genealogico' @{p_pessoa_referencia_id=$ownerPid;p_limite=200}
  $mapPeople=@($map.pessoas);$mapPets=@($map.pets)
  Check 'map_separates_pets' ((@($mapPeople|Where-Object {$_.tipo -eq 'pet'}).Count -eq 0) -and (@($mapPets|Where-Object {$_.id -eq $pet.id}).Count -eq 1)) "people=$($mapPeople.Count);pets=$($mapPets.Count)"

  $step='invite'
  $invite1=Rpc $ownerJwt 'criar_convite_familiar_transacional' @{p_email_destino="r219.invited.$run@example.invalid";p_pessoa_id=[int]$invitePerson.id;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null}
  $invite2=Rpc $ownerJwt 'criar_convite_familiar_transacional' @{p_email_destino="r219.invited.$run@example.invalid";p_pessoa_id=[int]$invitePerson.id;p_tipo_conteudo_alvo=$null;p_conteudo_id_alvo=$null;p_papel_sugerido=$null}
  $inviteId=[int]$invite1.id
  Check 'invite_is_idempotent_and_linked' ($invite1.id -eq $invite2.id -and ([string]$invite1.token).Length -ge 32 -and ([string]$invite1.link).StartsWith('aeterna://convite?token=')) "invite_id=$inviteId"
  $listedRaw=Rpc $ownerJwt 'listar_convites_familiares_autenticado' @{}
  $listed=if($listedRaw.value){@($listedRaw.value)}else{@($listedRaw)}
  Check 'invite_listing_includes_sender' (@($listed|Where-Object {$_.id -eq $inviteId}).Count -eq 1) "listed=$($listed.Count)"
  $rejected=Rpc $ownerJwt 'recusar_convite_familiar_transacional' @{p_convite_id=$inviteId}
  Check 'invite_rejection_is_transactional' ($rejected.status -eq 'recusado') "status=$($rejected.status)"

  $report=[ordered]@{run=$run;results=$results;cleanup='pending'}
} catch {
  $detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message}
  $report=[ordered]@{run=$run;results=$results;error="step=$step;$detail";cleanup='pending'}
} finally {
  try {
    $cleanup="delete from public.convites_familiares where usuario_origem_id=$ownerPid or pessoa_id in($($people -join ',')); delete from public.pessoas_relacionamento_sugestoes where criado_por_id=$ownerPid or pessoa_referencia_id in($($people -join ',')) or pessoa_candidata_id in($($people -join ',')); delete from public.pessoas_relacionamentos where usuario_id=$ownerPid or pessoa_a_id in($($people -join ',')) or pessoa_b_id in($($people -join ',')); delete from public.pessoas where id in($($people -join ',')); delete from public.auth_identity_migration_events where pessoa_id=$ownerPid; delete from public.pessoas where id=$ownerPid;"
    Sql $cleanup|Out-Null
    if($owner.auth_user_id){Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($owner.auth_user_id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}
    $report.cleanup='synthetic people relationships suggestions invite and Auth identity removed'
  } catch {$report.cleanup='cleanup_error_sanitized'}
}
$report|ConvertTo-Json -Depth 30
if(@($results|Where-Object {-not $_.passed}).Count -gt 0){throw 'r219_genealogy_fixture_failed'}
