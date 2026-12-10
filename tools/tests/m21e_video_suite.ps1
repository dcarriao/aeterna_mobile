$ErrorActionPreference = 'Stop'
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Cred { [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct X { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
[DllImport("advapi32.dll",CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
public static string Read(string t){IntPtr p;if(!CredRead(t,1,0,out p))return null;var x=Marshal.PtrToStructure<X>(p);var v=Marshal.PtrToStringUni(x.B,(int)x.S/2);CredFree(p);return v;}}
'@
$pat=[Cred]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $pat"}
$anon=(@($keys)|Where-Object {$_.name -eq 'anon'}).api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co'; $stamp=[DateTime]::UtcNow.ToString('yyyyMMddHHmmssfff'); $people=@()
try {
  foreach($label in @('a','b')) {
    $email="m21e.$stamp.$label@example.invalid"; $password="M21E!$stamp$label"
    $r=Invoke-RestMethod -Method Post -Uri "$base/functions/v1/auth-identity-bridge" -Headers @{apikey=$anon;Authorization="Bearer $anon"} -ContentType 'application/json' -Body (@{email=$email;password=$password;nome="M21E $label";sobrenome='Synthetic'}|ConvertTo-Json)
    if(-not $r.access_token -or -not $r.pessoa_id){throw 'auth bridge did not return a session'}
    $people += [pscustomobject]@{email=$email;access=$r.access_token;pid=[int]$r.pessoa_id}
  }
  $a=$people[0];$b=$people[1];$path="usuario_$($a.pid)/app_mobile/m21e-$stamp.mp4";$plain=[Text.Encoding]::UTF8.GetBytes('m21e-video-integrity')
  if($a.access.Length -lt 100){throw 'access token unexpectedly short'}
  $ha=@{apikey=$anon;Authorization="Bearer $($a.access)";'Content-Type'='application/json';Prefer='return=representation'}
  $session=Invoke-RestMethod -Method Get -Uri "$base/auth/v1/user" -Headers @{apikey=$anon;Authorization="Bearer $($a.access)"}
  if(-not $session.id){throw 'JWT session validation failed'}
  Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/videos/$path" -Headers @{apikey=$anon;Authorization="Bearer $($a.access)";'Content-Type'='video/mp4'} -Body $plain|Out-Null
  $memory=Invoke-RestMethod -Method Post -Uri "$base/rest/v1/memorias" -Headers $ha -Body (@{titulo="M21E $stamp";conteudo='synthetic';origem='app_mobile';usuario_id=$a.pid;visibilidade='contatos'}|ConvertTo-Json)
  $mid=[int]$memory[0].id
  $video=Invoke-RestMethod -Method Post -Uri "$base/rest/v1/videos" -Headers $ha -Body (@{usuario_id=$a.pid;titulo='synthetic';caminho_arquivo=$path}|ConvertTo-Json)
  Invoke-RestMethod -Method Post -Uri "$base/rest/v1/memoria_videos" -Headers $ha -Body (@{memoria_id=$mid;video_id=[int]$video[0].id}|ConvertTo-Json)|Out-Null
  Invoke-RestMethod -Method Post -Uri "$base/rest/v1/conteudo_permissoes" -Headers $ha -Body (@{tipo_conteudo='memoria';conteudo_id=$mid;pessoa_id=$b.pid;papel='compartilhado'}|ConvertTo-Json)|Out-Null
  $hb=@{apikey=$anon;Authorization="Bearer $($b.access)";'Content-Type'='application/json'}
  $signed=Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/sign/videos/$path" -Headers $hb -Body '{"expiresIn":60}'
  $download=Invoke-WebRequest -Uri ("$base/storage/v1$($signed.signedURL)") -UseBasicParsing
  $stream=New-Object IO.MemoryStream; $download.RawContentStream.CopyTo($stream); $downloadBytes=$stream.ToArray(); $stream.Dispose()
  $actual=([BitConverter]::ToString(([Security.Cryptography.SHA256]::Create()).ComputeHash($downloadBytes))).Replace('-','').ToLowerInvariant()
  $expected=([BitConverter]::ToString(([Security.Cryptography.SHA256]::Create()).ComputeHash($plain))).Replace('-','').ToLowerInvariant()
  if($download.StatusCode -ne 200 -or $actual -ne $expected){throw 'video download integrity failed'}
  Invoke-RestMethod -Method Delete -Uri "$base/rest/v1/conteudo_permissoes?tipo_conteudo=eq.memoria&conteudo_id=eq.$mid&pessoa_id=eq.$($b.pid)" -Headers $ha|Out-Null
  try { Invoke-RestMethod -Method Post -Uri "$base/storage/v1/object/sign/videos/$path" -Headers $hb -Body '{"expiresIn":60}'|Out-Null; throw 'revoked signature unexpectedly issued' } catch { if($_.Exception.Message -eq 'revoked signature unexpectedly issued'){throw} }
  'video_download_status=200 integrity=pass revoked_new_signature=blocked'
} finally {
  $env:PGPASSWORD=[Cred]::Read('SupabaseDatabase-aeterna')
  $sql="begin; create temp table x as select id,auth_user_id from public.pessoas where email like 'm21e.%@example.invalid'; create temp table m as select id from public.memorias where usuario_id in(select id from x); delete from public.conteudo_permissoes where pessoa_id in(select id from x) or conteudo_id in(select id from m); delete from public.memoria_videos where memoria_id in(select id from m); delete from public.videos where usuario_id in(select id from x); delete from public.memorias where id in(select id from m); delete from public.auth_identity_migration_events where pessoa_id in(select id from x); delete from public.pessoas where id in(select id from x); delete from auth.users where id in(select auth_user_id from x); commit;"
  & 'C:\Users\dcarriao\AppData\Local\Temp\opencode\postgresql17\pgsql\bin\psql.exe' --host=aws-1-us-west-2.pooler.supabase.com --port=5432 --username=postgres.zfpvfljmnlgsqiqdxmka --dbname=postgres --set=sslmode=require --no-password --command=$sql|Out-Null
}
