$ErrorActionPreference = 'Stop'

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class R21Credential {
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string t) { IntPtr p; if(!CredRead(t,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var v=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return v; }
}
'@

$management=[R21Credential]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}
$anon=(@($keys)|Where-Object name -eq 'anon').api_key
$service=(@($keys)|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co';$run=[guid]::NewGuid().ToString('N')
$ownerEmail="r21participant.owner.$run@example.invalid";$outsiderEmail="r21participant.outsider.$run@example.invalid"
$results=[System.Collections.Generic.List[object]]::new();$owner=$null;$outsider=$null;$ids=@();$memorialIds=@();$memoryId=$null
function Json($m,$u,$h,$b){Invoke-RestMethod -Method $m -Uri $u -Headers $h -ContentType 'application/json' -Body ($b|ConvertTo-Json -Depth 20)}
function Rpc($jwt,$n,$p){Json Post "$base/rest/v1/rpc/$n" @{apikey=$anon;Authorization="Bearer $jwt"} $p}
function Sql($q){Json Post 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' @{Authorization="Bearer $management"} @{query=$q}}
function Row($v){if($v.value){return @($v.value)[0]}return $v}
function Check($n,$p,$d){$results.Add([ordered]@{scenario=$n;passed=[bool]$p;detail=$d})}
try {
  $owner=Json Post "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$ownerEmail;password="R21Participant!$run";nome='R21 Participant Owner';sobrenome='Test'}
  $outsider=Json Post "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$outsiderEmail;password="R21Outsider!$run";nome='R21 Participant Outsider';sobrenome='Test'}
  $h=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}
  function Person($nome,$tipo,$falecido) { $r=Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $h -ContentType 'application/json' -Body (@{nome=$nome;tipo=$tipo;situacao='pendente';falecido=$falecido;criado_por_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing; return @($r.Content|ConvertFrom-Json)[0] }
  $liveHuman=Person "R21 Live Human $run" 'humano' $false;$deadHuman=Person "R21 Dead Human $run" 'humano' $true;$livePet=Person "R21 Live Pet $run" 'pet' $false;$deadPet=Person "R21 Dead Pet $run" 'pet' $true;$orphan=Person "R21 Orphan Dead $run" 'humano' $true;$ids=@([int]$liveHuman.id,[int]$deadHuman.id,[int]$livePet.id,[int]$deadPet.id,[int]$orphan.id)
  $memA=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memoriais" -Headers $h -ContentType 'application/json' -Body (@{nome=$deadHuman.nome;parentesco='Fixture';usuario_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $memB=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memoriais" -Headers $h -ContentType 'application/json' -Body (@{nome=$deadPet.nome;parentesco='Fixture';usuario_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $memorialIds=@([int]$memA.id,[int]$memB.id)
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $h -ContentType 'application/json' -Body (@{memorial_id=[int]$memA.id;pessoa_id=[int]$deadHuman.id}|ConvertTo-Json) -UseBasicParsing|Out-Null
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $h -ContentType 'application/json' -Body (@{memorial_id=[int]$memB.id;pessoa_id=[int]$deadPet.id}|ConvertTo-Json) -UseBasicParsing|Out-Null
  $memory=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorias" -Headers $h -ContentType 'application/json' -Body (@{titulo="R21 Participant Memory $run";conteudo='Fixture';categoria='momentos';visibilidade='privado';usuario_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0];$memoryId=[int]$memory.id
  $ownerJwt=$owner.access_token;$outsiderJwt=$outsider.access_token
  Rpc $ownerJwt substituir_permissoes_memoria @{p_memoria_id=$memoryId;p_pessoa_ids=$ids;p_papel='participante'}|Out-Null
  $first=Row (Sql "select count(*) filter(where papel='participante')::int as participants from public.conteudo_permissoes where tipo_conteudo='memoria' and conteudo_id=$memoryId")
  $auto=Row (Sql "select count(*) filter(where origem='automatica_participacao')::int as automatic, count(*) filter(where origem='explicita')::int as explicit from public.memoria_memoriais where memoria_id=$memoryId")
  Check 'all_identity_types_participate' ([int]$first.participants -eq 5 -and [int]$auto.automatic -eq 2) "participants=$($first.participants);automatic=$($auto.automatic)"
  Rpc $ownerJwt associar_memoria_memorial @{p_memoria_id=$memoryId;p_memorial_id=[int]$memA.id}|Out-Null
  $reduced=@([int]$liveHuman.id,[int]$livePet.id,[int]$orphan.id);Rpc $ownerJwt substituir_permissoes_memoria @{p_memoria_id=$memoryId;p_pessoa_ids=$reduced;p_papel='participante'}|Out-Null
  $after=Row (Sql "select count(*) filter(where papel='participante')::int as participants from public.conteudo_permissoes where tipo_conteudo='memoria' and conteudo_id=$memoryId");$links=Row (Sql "select count(*) filter(where origem='automatica_participacao')::int as automatic,count(*) filter(where origem='explicita')::int as explicit from public.memoria_memoriais where memoria_id=$memoryId")
  Check 'remove_only_automatic_association' ([int]$after.participants -eq 3 -and [int]$links.automatic -eq 0 -and [int]$links.explicit -eq 1) "participants=$($after.participants);automatic=$($links.automatic);explicit=$($links.explicit)"
  $blocked=$false;try{Rpc $outsiderJwt substituir_permissoes_memoria @{p_memoria_id=$memoryId;p_pessoa_ids=@();p_papel='participante'}|Out-Null}catch{$blocked=$true};Check 'non_owner_cannot_replace_participants' $blocked "blocked=$blocked"
  $result=[ordered]@{run=$run;memory_id=$memoryId;memorial_ids=$memorialIds;results=$results;cleanup='pending'}
}catch{$detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message};$result=[ordered]@{run=$run;results=$results;error="fixture_failure:$detail";cleanup='pending'}}finally{try{$sql="delete from public.auth_identity_migration_events where pessoa_id in(select id from public.pessoas where email in('$ownerEmail','$outsiderEmail'));delete from public.conteudo_permissoes where tipo_conteudo='memoria' and conteudo_id=$memoryId;delete from public.memorias where id=$memoryId;delete from public.memorial_pessoas where memorial_id in($($memorialIds -join ','));delete from public.memoriais where id in($($memorialIds -join ','));delete from public.pessoas where id in($($ids -join ',')) or email in('$ownerEmail','$outsiderEmail');";Sql $sql|Out-Null;foreach($email in @($ownerEmail,$outsiderEmail)){$us=Sql "select id from auth.users where email='$email'";foreach($u in @($us)){try{Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($u.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}catch{}}};$result.cleanup='synthetic people, memorials, memory, links and Auth identities removed'}catch{$result.cleanup='cleanup_error_sanitized'}}
$result|ConvertTo-Json -Depth 20
