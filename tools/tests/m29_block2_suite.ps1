$ErrorActionPreference='Stop'
Add-Type @'
using System;using System.Runtime.InteropServices;public static class M29B{[StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]public struct C{public uint F,T;public IntPtr N,M;public long L;public uint S;public IntPtr B;public uint P,A;public IntPtr At,Al,U;}[DllImport("advapi32.dll",CharSet=CharSet.Unicode)]public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);[DllImport("advapi32.dll")]public static extern void CredFree(IntPtr p);public static string R(string t){IntPtr p;if(!CredRead(t,1,0,out p))throw new Exception("credential_missing");var c=Marshal.PtrToStructure<C>(p);var s=Marshal.PtrToStringUni(c.B,(int)c.S/2);CredFree(p);return s;}}
'@
$pat=[M29B]::R('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $pat"}
$anon=(@($keys)|Where-Object name -eq 'anon').api_key
$service=(@($keys)|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
$stamp=[guid]::NewGuid().ToString('N');$pathPhoto="m29/$stamp/photo.jpg";$pathVideo="m29/$stamp/video.mp4";$people=@();$memoryId=$null;$photoId=$null;$videoId=$null;$protectedId=$null
$report=[ordered]@{block='content';results=@();cleanup=$null;error=$null}
function JsonRequest($method,$uri,$headers,$value){try{Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($value|ConvertTo-Json -Depth 10)}catch{$b='';try{$r=New-Object IO.StreamReader($_.Exception.Response.GetResponseStream());$b=$r.ReadToEnd()}catch{};throw "request_failed uri=$uri status=$([int]$_.Exception.Response.StatusCode) body=$b"}}
function Rpc($jwt,$name,$params){JsonRequest Post "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params}
function AddResult($name,$passed,$detail){$report.results += [ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}}
function HashBytes([byte[]]$bytes){$sha=[Security.Cryptography.SHA256]::Create();try{([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}}
function Sign($jwt,$bucket,$path){JsonRequest Post "$base/storage/v1/object/sign/$bucket/$path" @{apikey=$anon;Authorization="Bearer $jwt"} @{expiresIn=120}}
function TrySign($jwt,$bucket,$path){try{Sign $jwt $bucket $path}catch{$null}}
try {
  # Fixture identities are synthetic; administrative credentials are used only here.
  foreach($label in @('owner','minor','participant','outsider')) {
    $u=JsonRequest Post "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email="m29b2.$stamp.$label@example.invalid";password="M29B2!$label";nome="M29B2 $label"}
    $people += [pscustomobject]@{label=$label;id=[int]$u.pessoa_id;jwt=$u.access_token}
  }
  $owner=$people[0];$minor=$people[1];$participant=$people[2];$outsider=$people[3]
  JsonRequest Post "$base/rest/v1/platform_moderators" @{apikey=$service;Authorization="Bearer $service"} @{pessoa_id=$owner.id;active=$true}|Out-Null
  $photoBytes=[Text.Encoding]::UTF8.GetBytes("m29b2-photo-$stamp");$videoBytes=[Text.Encoding]::UTF8.GetBytes("m29b2-video-$stamp")
  Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/fotos/$pathPhoto" -Headers @{apikey=$service;Authorization="Bearer $service";'Content-Type'='application/octet-stream'} -Body $photoBytes|Out-Null
  Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/videos/$pathVideo" -Headers @{apikey=$service;Authorization="Bearer $service";'Content-Type'='application/octet-stream'} -Body $videoBytes|Out-Null
  $objects=Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/list/fotos" -Headers @{apikey=$service;Authorization="Bearer $service"} -ContentType application/json -Body (@{prefix="m29/$stamp";limit=20}|ConvertTo-Json)
  $videoObjects=Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/list/videos" -Headers @{apikey=$service;Authorization="Bearer $service"} -ContentType application/json -Body (@{prefix="m29/$stamp";limit=20}|ConvertTo-Json)
  AddResult 'physical_objects_exist' (@($objects).Count -eq 1 -and @($videoObjects).Count -eq 1) "photo=$(@($objects).Count);video=$(@($videoObjects).Count)"
  $mem=JsonRequest Post "$base/rest/v1/memorias" @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'} @{titulo="M29B2 $stamp";conteudo='synthetic';usuario_id=$owner.id;visibilidade='contatos'};$memoryId=[int](@($mem)[0].id)
  $photo=JsonRequest Post "$base/rest/v1/fotos" @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'} @{titulo='M29B2 photo';caminho_arquivo=$pathPhoto;usuario_id=$owner.id;visibilidade='contatos'};$photoId=[int](@($photo)[0].id)
  $video=JsonRequest Post "$base/rest/v1/videos" @{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'} @{titulo='M29B2 video';caminho_arquivo=$pathVideo;usuario_id=$owner.id};$videoId=[int](@($video)[0].id)
  JsonRequest Post "$base/rest/v1/memoria_fotos" @{apikey=$service;Authorization="Bearer $service"} @{memoria_id=$memoryId;foto_id=$photoId}|Out-Null;JsonRequest Post "$base/rest/v1/memoria_videos" @{apikey=$service;Authorization="Bearer $service"} @{memoria_id=$memoryId;video_id=$videoId}|Out-Null
  Rpc $owner.jwt classify_minor_subject @{p_pessoa_id=$minor.id;p_represented_minor=$true;p_account_holder_minor=$false;p_status='confirmed_minor';p_source='synthetic'}|Out-Null
  $protected=Rpc $owner.jwt classify_minor_content @{p_minor_pessoa_id=$minor.id;p_target_type='memory';p_target_id=$memoryId;p_sharing_policy='explicit_authorization'};$protectedId=[int]$protected.id
  $auth=Rpc $owner.jwt set_minor_content_authorization @{p_protected_content_id=$protectedId;p_grantee_pessoa_id=$participant.id;p_active=$true;p_expires_at=((Get-Date).ToUniversalTime().AddHours(1).ToString('o'))};AddResult 'explicit_authorization_created' ($auth.status -eq 'approved') 'participant authorization approved'
  $memoryAllowed=Rpc $participant.jwt pessoa_pode_acessar_memoria @{p_memoria_id=$memoryId};$mediaAllowed=Rpc $participant.jwt pessoa_pode_acessar_midia @{p_bucket='fotos';p_path=$pathPhoto};AddResult 'server_authorization_helpers' ($memoryAllowed -eq $true -and $mediaAllowed -eq $true) "memory=$memoryAllowed;media=$mediaAllowed"
  $photoUrl=Sign $participant.jwt 'fotos' $pathPhoto;$videoUrl=Sign $participant.jwt 'videos' $pathVideo
  $photoDownload=Invoke-WebRequest -UseBasicParsing -Uri "$base/storage/v1$($photoUrl.signedURL)";$videoDownload=Invoke-WebRequest -UseBasicParsing -Uri "$base/storage/v1$($videoUrl.signedURL)";$photoDownloaded=[byte[]]$photoDownload.Content;$videoDownloaded=[byte[]]$videoDownload.Content
  AddResult 'authorized_signed_download_sha256' ((HashBytes $photoDownloaded -eq (HashBytes $photoBytes)) -and (HashBytes $videoDownloaded -eq (HashBytes $videoBytes))) 'participant JWT downloaded both synthetic objects'
  AddResult 'unauthorized_new_urls_blocked' ((TrySign $outsider.jwt 'fotos' $pathPhoto) -eq $null -and (TrySign $outsider.jwt 'videos' $pathVideo) -eq $null) 'outsider cannot issue signed URLs'
  $revoked=Rpc $owner.jwt set_minor_content_authorization @{p_protected_content_id=$protectedId;p_grantee_pessoa_id=$participant.id;p_active=$false};AddResult 'revocation_recorded' ($revoked.status -eq 'revoked') 'authorization revoked'
  AddResult 'revocation_blocks_new_urls' ((TrySign $participant.jwt 'fotos' $pathPhoto) -eq $null -and (TrySign $participant.jwt 'videos' $pathVideo) -eq $null) 'participant denied after revocation'
  AddResult 'physical_objects_preserved' ((TrySign $participant.jwt 'fotos' $pathPhoto) -eq $null -and (Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/list/fotos" -Headers @{apikey=$service;Authorization="Bearer $service"} -ContentType application/json -Body (@{prefix="m29/$stamp";limit=20}|ConvertTo-Json)).Count -eq 1) 'objects remain physical after authorization revocation'
}catch{$report.error=$_.Exception.Message}
finally{$report.cleanup='psql_and_storage_cleanup_pending';$report|ConvertTo-Json -Depth 20|Set-Content -Encoding UTF8 'docs/monetizacao/m29_block2_report.json'}
