$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R219ProgressiveFixtureCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string t) { IntPtr p; if(!CredRead(t,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management=[R219ProgressiveFixtureCredential]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}
$anon=($keys|Where-Object name -eq 'anon').api_key
$service=($keys|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run=[guid]::NewGuid().ToString('N')
$owner=$null;$other=$null;$people=@();$results=[System.Collections.Generic.List[object]]::new();$step='start'

function Json($method,$uri,$headers,$body) { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 40) }
function Rpc($jwt,$name,$params) {
  try { return Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
  catch { $response=$_.Exception.Response; if($response){$reader=New-Object IO.StreamReader($response.GetResponseStream());$body=$reader.ReadToEnd();throw "rpc_${name}_$([int]$response.StatusCode):$body"}; throw }
}
function Sql($query) { Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' -Headers @{Authorization="Bearer $management"} -ContentType 'application/json' -Body (@{query=$query}|ConvertTo-Json -Depth 40) }
function Check($name,$passed,$detail) { $results.Add([ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}) }

try {
  $step='create_authenticated_owners'
  $owner=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r219.map.$run@example.invalid";password="R219!$run";nome='R219 Map Owner';sobrenome='Synthetic'}
  $other=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="r219.map.other.$run@example.invalid";password="R219!$run";nome='R219 Other Owner';sobrenome='Synthetic'}
  $ownerPid=[int]$owner.pessoa_id;$otherPid=[int]$other.pessoa_id
  $headers=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}

  function Person($name,$type='humano') {
    $row=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $headers -ContentType 'application/json' -Body (@{nome="$name $run";tipo=$type;situacao='pendente';falecido=$false;criado_por_id=$ownerPid}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
    $script:people += [int]$row.id; return $row
  }
  function Rel($a,$b,$tipo,$inverse) {
    $rows=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/tipos_relacionamento?select=id,rotulo_a_para_b,rotulo_b_para_a&id=eq.$tipo" -Headers $headers)
    $t=$rows[0];$aLabel=$t.rotulo_b_para_a;$bLabel=$t.rotulo_a_para_b
    Sql "insert into public.pessoas_relacionamentos(usuario_id,pessoa_a_id,pessoa_b_id,tipo,relacao_a_para_b,relacao_b_para_a,confirmado,observacoes) values($ownerPid,$a,$b,'$tipo','$($aLabel.Replace("'","''"))','$($bLabel.Replace("'","''"))',true,'r219 progressive synthetic'),($ownerPid,$b,$a,'$inverse','$($bLabel.Replace("'","''"))','$($aLabel.Replace("'","''"))',true,'r219 progressive synthetic');"|Out-Null
  }

  $parent=Person 'R219 Parent';$grandparent=Person 'R219 Grandparent';$child=Person 'R219 Child';$grandchild=Person 'R219 Grandchild';$spouse=Person 'R219 Spouse';$stepchild=Person 'R219 Stepchild';$stepParent=Person 'R219 Step Parent';$spouseParent=Person 'R219 Spouse Parent';$spouseSibling=Person 'R219 Spouse Sibling';$childSpouse=Person 'R219 Child Spouse';$pet=Person 'R219 Pet' 'pet'
  Rel $ownerPid $parent.id 'PAI' 'FILHO';Rel $parent.id $grandparent.id 'PAI' 'FILHO';Rel $ownerPid $child.id 'FILHO' 'PAI';Rel $child.id $grandchild.id 'FILHO' 'PAI';Rel $ownerPid $spouse.id 'CONJUGE' 'CONJUGE';Rel $spouse.id $stepchild.id 'ENTEADO' 'PADRASTO';Rel $parent.id $stepParent.id 'CONJUGE' 'CONJUGE';Rel $spouse.id $spouseParent.id 'PAI' 'FILHO';Rel $spouse.id $spouseSibling.id 'IRMAO' 'IRMAO';Rel $child.id $childSpouse.id 'CONJUGE' 'CONJUGE';Rel $ownerPid $pet.id 'PET_DE' 'TUTOR'

  $step='affinity_suggestions_and_cycle_guard'
  $affinityResponse=Rpc $owner.access_token 'listar_sugestoes_genealogicas' @{p_pessoa_referencia_id=$ownerPid}
  $affinity=@();$affinityCount=@($affinityResponse.tipo_sugerido).Count
  for($i=0;$i -lt $affinityCount;$i++){$affinity += [pscustomobject]@{id=$affinityResponse.id[$i];tipo_sugerido=$affinityResponse.tipo_sugerido[$i];natureza=$affinityResponse.natureza[$i];fundamentacao=$affinityResponse.fundamentacao[$i];evidencias=$affinityResponse.evidencias[$i]}}
  $affinityTypes=@($affinity|ForEach-Object {$_.tipo_sugerido})
  $evidenceCount=@($affinity|Where-Object {$_.natureza -eq 'possivel' -and -not [string]::IsNullOrWhiteSpace([string]$_.fundamentacao) -and $null -ne $_.evidencias}).Count
  $affinityDetails=@($affinity|ForEach-Object { "$($_.tipo_sugerido):$($_.natureza):fund=$(-not [string]::IsNullOrWhiteSpace([string]$_.fundamentacao)):evidence=$($null -ne $_.evidencias)" }) -join ';'
  Check 'affinity_suggestions_have_evidence' (($affinityTypes -contains 'SOGRO') -and ($affinityTypes -contains 'GENRO') -and ($affinityTypes -contains 'CUNHADO') -and ($affinityTypes -contains 'PADRASTO') -and ($affinityTypes -contains 'MADRASTA') -and ($affinityTypes -contains 'ENTEADO') -and ($evidenceCount -ge 6)) "types=$($affinityTypes -join ',');evidence=$evidenceCount;details=$affinityDetails"
  $alternatives=@(); foreach($row in @($affinity)){if($row.tipo_sugerido -eq 'PADRASTO' -or $row.tipo_sugerido -eq 'MADRASTA'){$alternatives += [int]$row.id}}
  $alternativeRejected=$false
  try { Rpc $owner.access_token 'confirmar_sugestoes_genealogicas' @{p_sugestao_ids=$alternatives}|Out-Null } catch { $alternativeRejected=$true }
  Check 'collective_incompatible_alternatives_rejected' ($alternativeRejected) "alternative_ids=$($alternatives -join ',')"
  $cycleValid=Rpc $owner.access_token 'r219_validar_ciclo_genealogico' @{p_referencia_id=$ownerPid;p_candidata_id=[int]$parent.id;p_tipo='FILHO'}
  Check 'genealogical_cycle_rejected' ($cycleValid -eq $false) "valid=$cycleValid"

  $step='ascending_depth_one'
  $up=Rpc $owner.access_token 'obter_mapa_familiar_expansao' @{p_pessoa_referencia_id=$ownerPid;p_direcao='ascendentes';p_profundidade=1;p_limite=100}
  $upIds=@($up.pessoas|ForEach-Object {$_.id});$upGen=@($up.pessoas|ForEach-Object {$_.geracao})
  Check 'ascending_depth_one' (($upIds -contains $ownerPid) -and ($upIds -contains $parent.id) -and -not ($upIds -contains $grandparent.id) -and ($upGen -contains -1)) "ids=$($upIds -join ',')"
  Check 'ascending_can_expand' ($up.expansao.pode_expandir_ascendentes -eq $true) "value=$($up.expansao.pode_expandir_ascendentes)"

  $step='descending_depth_two'
  $down=Rpc $owner.access_token 'obter_mapa_familiar_expansao' @{p_pessoa_referencia_id=$ownerPid;p_direcao='descendentes';p_profundidade=2;p_limite=100}
  $downIds=@($down.pessoas|ForEach-Object {$_.id})
  Check 'descending_depth_two' (($downIds -contains $child.id) -and ($downIds -contains $grandchild.id) -and -not ($downIds -contains $parent.id)) "ids=$($downIds -join ',')"
  Check 'descending_generation' ((@($down.pessoas|Where-Object {$_.id -eq $child.id})[0].geracao -eq 1) -and (@($down.pessoas|Where-Object {$_.id -eq $grandchild.id})[0].geracao -eq 2)) 'child=1;grandchild=2'

  $step='both_nuclei_recomposed_pets'
  $both=Rpc $owner.access_token 'obter_mapa_familiar_expansao' @{p_pessoa_referencia_id=$ownerPid;p_direcao='ambas';p_profundidade=2;p_limite=100}
  $bothIds=@($both.pessoas|ForEach-Object {$_.id});$rootNucleus=@($both.nucleos|Where-Object {$_.pessoa_id -eq $ownerPid})[0]
  Check 'both_directions_and_generations' (($bothIds -contains $grandparent.id) -and ($bothIds -contains $grandchild.id) -and (@($both.pessoas|Where-Object {$_.geracao -eq -2}).Count -eq 1)) "people=$($bothIds.Count)"
  Check 'family_nucleus_spouse_children' ((@($rootNucleus.conjuges|Where-Object {$_ -eq $spouse.id}).Count -eq 1) -and (@($rootNucleus.filhos|Where-Object {$_ -eq $child.id}).Count -eq 1)) "nucleus=$($rootNucleus|ConvertTo-Json -Compress)"
  Check 'recomposed_family_and_pet_separation' ((@($both.nucleos|Where-Object {$_.pessoa_id -eq $spouse.id})[0].filhos -contains $stepchild.id) -and (@($both.pets|Where-Object {$_.id -eq $pet.id}).Count -eq 1) -and -not (@($both.pessoas|Where-Object {$_.id -eq $pet.id}).Count)) 'stepchild-and-pet-separated'
  Check 'progressive_boundary' ($both.expansao.pode_expandir_ascendentes -eq $false -and $both.expansao.pode_expandir_descendentes -eq $false) "up=$($both.expansao.pode_expandir_ascendentes);down=$($both.expansao.pode_expandir_descendentes)"

  $step='authorization'
  $unauthorized=$false
  try { Rpc $other.access_token 'obter_mapa_familiar_expansao' @{p_pessoa_referencia_id=$ownerPid;p_direcao='ambas';p_profundidade=1;p_limite=10}|Out-Null } catch { $unauthorized=$true }
  Check 'authorization_denies_unrelated_owner' $unauthorized 'unrelated authenticated owner rejected'
  $report=[ordered]@{run=$run;results=$results;cleanup='pending'}
} catch {
  $detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message}
  $report=[ordered]@{run=$run;results=$results;error="step=$step;$detail";cleanup='pending'}
} finally {
  try {
    $ids=($people + @($ownerPid,$otherPid)) -join ','
    Sql "delete from public.pessoas_relacionamentos where usuario_id in($ownerPid,$otherPid) or pessoa_a_id in($ids) or pessoa_b_id in($ids); delete from public.auth_identity_migration_events where pessoa_id in($ids); delete from public.pessoas where id in($ids);"|Out-Null
    if($owner.auth_user_id){Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($owner.auth_user_id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}
    if($other.auth_user_id){Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($other.auth_user_id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}
    $report.cleanup='synthetic authenticated owners, people, relationships and pets removed'
  } catch {$report.cleanup='cleanup_error_sanitized'}
}
$report|ConvertTo-Json -Depth 30
if(@($results|Where-Object {-not $_.passed}).Count -gt 0){throw 'r219_progressive_map_fixture_failed'}
