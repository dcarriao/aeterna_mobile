$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R20Credential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if (!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management = [R20Credential]::Read('SupabaseManagement-aeterna')
$keys = Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{ Authorization = "Bearer $management" }
$anon = (@($keys) | Where-Object name -eq 'anon').api_key
$service = (@($keys) | Where-Object name -eq 'service_role').api_key
$base = 'https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run = [guid]::NewGuid().ToString('N')
$ownerEmail = "r20avatar.owner.$run@example.invalid"
$outsiderEmail = "r20avatar.outsider.$run@example.invalid"
$paths = [System.Collections.Generic.List[string]]::new()
$results = [System.Collections.Generic.List[object]]::new()

function Invoke-Json($method, $uri, $headers, $body) {
  Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body | ConvertTo-Json -Depth 20)
}
function Invoke-Rpc($jwt, $name, $params) {
  Invoke-Json 'Post' "$base/rest/v1/rpc/$name" @{ apikey=$anon; Authorization="Bearer $jwt" } $params
}
function Add-Result($name, $passed, $detail) {
  $results.Add([ordered]@{ scenario=$name; passed=[bool]$passed; detail=$detail })
}
function Invoke-Sql($query) {
  Invoke-Json 'Post' 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' @{ Authorization="Bearer $management" } @{ query=$query }
}

$owner = $null
$outsider = $null
$petId = $null
$step = 'start'
try {
  $step = 'create_owner'
  $owner = Invoke-Json 'Post' "$base/functions/v1/auth-identity-bridge" @{ apikey=$anon; Authorization="Bearer $anon" } @{ email=$ownerEmail; password="R20Avatar!$run"; nome='R20 Fixture Owner'; sobrenome='Test' }
  $step = 'create_outsider'
  $outsider = Invoke-Json 'Post' "$base/functions/v1/auth-identity-bridge" @{ apikey=$anon; Authorization="Bearer $anon" } @{ email=$outsiderEmail; password="R20Outsider!$run"; nome='R20 Fixture Outsider'; sobrenome='Test' }
  $ownerHeaders = @{ apikey=$anon; Authorization="Bearer $($owner.access_token)" }
  $outsiderHeaders = @{ apikey=$anon; Authorization="Bearer $($outsider.access_token)" }
  $serviceHeaders = @{ apikey=$service; Authorization="Bearer $service" }
  $step = 'create_pet'; $petResponse = Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers @{ apikey=$service; Authorization="Bearer $service"; Prefer='return=representation' } -ContentType 'application/json' -Body (@{ nome="R20 Fixture Pet $run"; tipo='pet'; situacao='pendente'; criado_por_id=[int]$owner.pessoa_id } | ConvertTo-Json) -UseBasicParsing; $pet = @(($petResponse.Content | ConvertFrom-Json))[0]
  $petId = [int]$pet.id
  $png = [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')
  $step = 'create_space'; Invoke-Sql "insert into public.billing_spaces(owner_pessoa_id,plan_code,capacity_bytes) select $($owner.pessoa_id),'free',1000000 where not exists(select 1 from public.billing_spaces where owner_pessoa_id=$($owner.pessoa_id) and storage_state<>'closed');" | Out-Null
  $step = 'read_space'; $spaceBefore = Invoke-Rpc $owner.access_token 'billing_storage_capacity' @{}
  $path1 = "usuario_$($owner.pessoa_id)/app_mobile/r20_$run`_1.png"; $paths.Add($path1)
  $step = 'resolve_actor'; $actor = Invoke-Rpc $owner.access_token 'pessoa_autenticada_id' @{}
  $step = 'reserve_1'; $reserve1 = Invoke-Rpc $owner.access_token 'billing_reserve_storage' @{ p_idempotency_key="r20-avatar-1-$run"; p_bucket_id='fotos'; p_object_path=$path1; p_reserved_bytes=$png.Length }
  $upload1 = Invoke-WebRequest -Method Post -Uri "$base/storage/v1/object/fotos/$path1" -Headers @{ apikey=$anon; Authorization="Bearer $($owner.access_token)"; 'Content-Type'='image/png' } -Body $png -UseBasicParsing
  $step = 'associate_1'; $assoc1 = Invoke-Rpc $owner.access_token 'associar_avatar_pet' @{ p_pet_id=$petId; p_reservation_id=[int]$reserve1.id; p_bucket_id='fotos'; p_object_path=$path1; p_actual_bytes=$png.Length; p_content_type='image/png' }
  $current1 = @(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/pessoas?select=foto_perfil&id=eq.$petId" -Headers $serviceHeaders)[0].foto_perfil
  Add-Result 'reservation_upload_association' ($current1 -eq $path1 -and $upload1.StatusCode -eq 200 -and $assoc1.object_path -eq $path1) "path=$current1;bytes=$($png.Length)"

  $signed = Invoke-Json 'Post' "$base/storage/v1/object/sign/fotos/$path1" $ownerHeaders @{ expiresIn=60 }
  $download = Invoke-WebRequest -Method Get -Uri "$base/storage/v1$($signed.signedURL)" -UseBasicParsing
  Add-Result 'signed_url_download' ($download.StatusCode -eq 200 -and $download.RawContentLength -eq $png.Length) "status=$($download.StatusCode);bytes=$($download.RawContentLength)"

  $path2 = "usuario_$($owner.pessoa_id)/app_mobile/r20_$run`_2.png"; $paths.Add($path2)
  $reserve2 = Invoke-Rpc $owner.access_token 'billing_reserve_storage' @{ p_idempotency_key="r20-avatar-2-$run"; p_bucket_id='fotos'; p_object_path=$path2; p_reserved_bytes=$png.Length }
  Invoke-WebRequest -Method Post -Uri "$base/storage/v1/object/fotos/$path2" -Headers @{ apikey=$anon; Authorization="Bearer $($owner.access_token)"; 'Content-Type'='image/png' } -Body $png -UseBasicParsing | Out-Null
  Invoke-Rpc $owner.access_token 'associar_avatar_pet' @{ p_pet_id=$petId; p_reservation_id=[int]$reserve2.id; p_bucket_id='fotos'; p_object_path=$path2; p_actual_bytes=$png.Length; p_content_type='image/png' } | Out-Null
  $current2 = @(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/pessoas?select=foto_perfil&id=eq.$petId" -Headers $serviceHeaders)[0].foto_perfil
  $oldObject = Invoke-WebRequest -Method Get -Uri "$base/storage/v1/object/fotos/$path1" -Headers $serviceHeaders -UseBasicParsing
  Add-Result 'safe_replacement' ($current2 -eq $path2 -and $oldObject.StatusCode -eq 200) "current=$current2;old_status=$($oldObject.StatusCode)"

  $path3 = "usuario_$($owner.pessoa_id)/app_mobile/r20_$run`_missing.png"; $paths.Add($path3)
  $reserve3 = Invoke-Rpc $owner.access_token 'billing_reserve_storage' @{ p_idempotency_key="r20-avatar-3-$run"; p_bucket_id='fotos'; p_object_path=$path3; p_reserved_bytes=$png.Length }
  $failedMissing = $false
  try { Invoke-Rpc $owner.access_token 'associar_avatar_pet' @{ p_pet_id=$petId; p_reservation_id=[int]$reserve3.id; p_bucket_id='fotos'; p_object_path=$path3; p_actual_bytes=$png.Length; p_content_type='image/png' } | Out-Null } catch { $failedMissing = $true }
  $current3 = @(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/pessoas?select=foto_perfil&id=eq.$petId" -Headers $serviceHeaders)[0].foto_perfil
  Add-Result 'missing_object_preserves_previous' ($failedMissing -and $current3 -eq $path2) "failed=$failedMissing;current=$current3"

  $path4 = "usuario_$($owner.pessoa_id)/app_mobile/r20_$run`_unauthorized.png"; $paths.Add($path4)
  $reserve4 = Invoke-Rpc $owner.access_token 'billing_reserve_storage' @{ p_idempotency_key="r20-avatar-4-$run"; p_bucket_id='fotos'; p_object_path=$path4; p_reserved_bytes=$png.Length }
  Invoke-WebRequest -Method Post -Uri "$base/storage/v1/object/fotos/$path4" -Headers @{ apikey=$anon; Authorization="Bearer $($owner.access_token)"; 'Content-Type'='image/png' } -Body $png -UseBasicParsing | Out-Null
  $failedUnauthorized = $false
  try { Invoke-Rpc $outsider.access_token 'associar_avatar_pet' @{ p_pet_id=$petId; p_reservation_id=[int]$reserve4.id; p_bucket_id='fotos'; p_object_path=$path4; p_actual_bytes=$png.Length; p_content_type='image/png' } | Out-Null } catch { $failedUnauthorized = $true }
  $current4 = @(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/pessoas?select=foto_perfil&id=eq.$petId" -Headers $serviceHeaders)[0].foto_perfil
  Add-Result 'unauthorized_association_blocked' ($failedUnauthorized -and $current4 -eq $path2) "failed=$failedUnauthorized;current=$current4"

  $spaceAfter = Invoke-Rpc $owner.access_token 'billing_storage_capacity' @{}
  $spaceBeforeRow = @($spaceBefore.value)[0]; $spaceAfterRow = @($spaceAfter.value)[0]
  $objectSummary = Invoke-Sql "select count(*)::int as objects,coalesce(sum(byte_size),0)::bigint as bytes,min(space_id) as min_space_id,max(space_id) as max_space_id from public.billing_storage_objects where owner_pessoa_id=$($owner.pessoa_id) and object_path like '%/app_mobile/r20_$run%';"
  $spaceSummary = Invoke-Sql "select consumption_bytes from public.billing_spaces where owner_pessoa_id=$($owner.pessoa_id);"
  $spaceSummaryRow = if ($spaceSummary.value) { @($spaceSummary.value)[0] } else { $spaceSummary }
  Add-Result 'quota_accounting' ([int]$objectSummary.objects -eq 2 -and [int64]$spaceSummaryRow.consumption_bytes -ge (2 * $png.Length)) "objects=$($objectSummary.objects);bytes=$($objectSummary.bytes);space_ids=$($objectSummary.min_space_id)-$($objectSummary.max_space_id);consumption=$($spaceSummaryRow.consumption_bytes)"
  $result = [ordered]@{ run=$run; owner_pessoa_id=$owner.pessoa_id; actor=$actor; space=$spaceBefore; pet_id=$petId; results=$results; cleanup='pending' }
} catch {
  $detail = $_.ErrorDetails.Message
  if ([string]::IsNullOrWhiteSpace($detail)) { $detail = $_.Exception.Message }
  $spaceCheck = Invoke-Sql "select id,owner_pessoa_id,storage_state from public.billing_spaces where owner_pessoa_id=$($owner.pessoa_id)"
  $petCheck = if ($petId) { Invoke-Sql "select id,tipo,criado_por_id,foto_perfil from public.pessoas where id=$petId" } else { $null }
  $result = [ordered]@{ run=$run; owner_pessoa_id=$owner.pessoa_id; actor=$actor; pet=$petCheck; space=$spaceBefore; space_check=$spaceCheck; results=$results; error="fixture_failure_step_${step}:$detail"; cleanup='pending' }
} finally {
  foreach ($path in $paths) { try { Invoke-RestMethod -Method Delete -Uri "$base/storage/v1/object/fotos/$path" -Headers @{ apikey=$service; Authorization="Bearer $service" } | Out-Null } catch {} }
  try {
    $cleanup = "delete from public.auth_identity_migration_events where pessoa_id in(select id from public.pessoas where email in('$ownerEmail','$outsiderEmail')); delete from public.billing_storage_objects where object_path like '%/app_mobile/r20_$run%'; delete from public.billing_storage_reservations where idempotency_key like 'r20-avatar-%-$run'; delete from public.billing_spaces where owner_pessoa_id in(select id from public.pessoas where email in('$ownerEmail','$outsiderEmail')); delete from public.pessoas where email in('$ownerEmail','$outsiderEmail');"
    Invoke-Sql $cleanup | Out-Null
    foreach ($email in @($ownerEmail,$outsiderEmail)) {
      $users = Invoke-Sql "select id from auth.users where email='$email'"
      foreach ($user in @($users)) { try { Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($user.id)" -Headers @{ apikey=$service; Authorization="Bearer $service" } | Out-Null } catch {} }
    }
    $result.cleanup='fixture pet, quota rows, objects and Auth identities removed'
  } catch { $result.cleanup='cleanup_error_sanitized' }
}
$result | ConvertTo-Json -Depth 20
