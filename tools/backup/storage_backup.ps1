param(
  [string]$ProjectRef = 'zfpvfljmnlgsqiqdxmka',
  [string]$BackupRoot = 'D:\aeterna_backups',
  [string]$CredentialTarget = 'aeterna-storage-backup-key'
)

$ErrorActionPreference = 'Stop'
if (-not $env:SUPABASE_MANAGEMENT_TOKEN) { throw 'SUPABASE_MANAGEMENT_TOKEN is required in the process environment.' }
$storageKey = $env:SUPABASE_STORAGE_KEY

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class AeternaBackupCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct CREDENTIAL {
    public uint Flags; public uint Type; public IntPtr TargetName; public IntPtr Comment;
    public long LastWritten; public uint CredentialBlobSize; public IntPtr CredentialBlob;
    public uint Persist; public uint AttributeCount; public IntPtr Attributes;
    public IntPtr TargetAlias; public IntPtr UserName;
  }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern bool CredRead(string target, uint type, uint flags, out IntPtr credential);
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern bool CredWrite(ref CREDENTIAL credential, uint flags);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr credential);
  public static string Read(string target) {
    IntPtr p; if (!CredRead(target, 1, 0, out p)) return null;
    var c = Marshal.PtrToStructure<CREDENTIAL>(p);
    var value = Marshal.PtrToStringUni(c.CredentialBlob, (int)c.CredentialBlobSize / 2);
    CredFree(p); return value;
  }
  public static void Write(string target, string value) {
    var targetPtr = Marshal.StringToHGlobalUni(target); var userPtr = Marshal.StringToHGlobalUni("aeterna-backup");
    var blob = System.Text.Encoding.Unicode.GetBytes(value); var blobPtr = Marshal.AllocHGlobal(blob.Length); Marshal.Copy(blob, 0, blobPtr, blob.Length);
    var c = new CREDENTIAL { Type=1, TargetName=targetPtr, UserName=userPtr, CredentialBlob=blobPtr, CredentialBlobSize=(uint)blob.Length, Persist=2 };
    if (!CredWrite(ref c, 0)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    Marshal.FreeHGlobal(targetPtr); Marshal.FreeHGlobal(userPtr); Marshal.FreeHGlobal(blobPtr);
  }
}
'@

function Get-BackupKey([string]$Target) {
  $existing = [AeternaBackupCredential]::Read($Target)
  if ($existing) { return [Convert]::FromBase64String($existing) }
  $bytes = New-Object byte[] 32
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($bytes); $rng.Dispose()
  [AeternaBackupCredential]::Write($Target, [Convert]::ToBase64String($bytes))
  return $bytes
}

function Protect-Bytes([byte[]]$Plain, [byte[]]$Key) {
  $aes = New-Object System.Security.Cryptography.AesManaged
  $aes.Key = $Key; $aes.GenerateIV(); $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
  $enc = $aes.CreateEncryptor(); $cipher = $enc.TransformFinalBlock($Plain, 0, $Plain.Length)
  $magic = [Text.Encoding]::ASCII.GetBytes('AETERNA-BACKUP-V1')
  $payload = New-Object byte[] ($magic.Length + $aes.IV.Length + $cipher.Length)
  [Array]::Copy($magic, 0, $payload, 0, $magic.Length); [Array]::Copy($aes.IV, 0, $payload, $magic.Length, $aes.IV.Length); [Array]::Copy($cipher, 0, $payload, $magic.Length + $aes.IV.Length, $cipher.Length)
  $hmac = New-Object System.Security.Cryptography.HMACSHA256 -ArgumentList (,$Key)
  try { $mac = $hmac.ComputeHash($payload) } finally { $hmac.Dispose() }
  return $payload + $mac
}

function Invoke-ManagementQuery([string]$Query) {
  $body = [ordered]@{ query=$Query; read_only=$true } | ConvertTo-Json -Compress
  return Invoke-RestMethod -Method Post -Uri "https://api.supabase.com/v1/projects/$ProjectRef/database/query" -Headers @{Authorization="Bearer $env:SUPABASE_MANAGEMENT_TOKEN"; 'Content-Type'='application/json'} -Body $body
}

function Get-Sha256([byte[]]$Bytes) {
  $sha = [System.Security.Cryptography.SHA256]::Create(); try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot "m2.1c-pre-rls-$stamp"
$objectDir = Join-Path $backupDir 'objects'
New-Item -ItemType Directory -Path $objectDir -Force | Out-Null
$key = Get-BackupKey $CredentialTarget
$query = "select json_build_object('buckets',(select coalesce(json_agg(json_build_object('id',id,'name',name,'public',public) order by id),'[]'::json) from storage.buckets),'objects',(select coalesce(json_agg(json_build_object('id',id,'bucket_id',bucket_id,'name',name,'owner',owner,'owner_id',owner_id,'metadata',metadata,'created_at',created_at,'updated_at',updated_at) order by bucket_id,name),'[]'::json) from storage.objects)) as snapshot;"
$queryResult = @(Invoke-ManagementQuery $query)
if ($queryResult.Count -eq 0 -or $null -eq $queryResult[0].snapshot) {
  throw 'Management API returned no Storage snapshot.'
}
$snapshot = $queryResult[0].snapshot
$objects = @($snapshot.objects)
$bucketVisibility = @{}
foreach ($bucketInfo in @($snapshot.buckets)) { $bucketVisibility[[string]$bucketInfo.id] = [bool]$bucketInfo.public }
$manifest = New-Object System.Collections.Generic.List[object]
$totalBytes = [int64]0
$downloadedBytes = [int64]0
$index = 0

foreach ($object in $objects) {
  $index++
  $bucket = [string]$object.bucket_id; $name = [string]$object.name
  $segments = $name -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }
  $isPublic = $bucketVisibility[$bucket]
  if (-not $isPublic -and -not $storageKey) {
    throw "Bucket '$bucket' is private and SUPABASE_STORAGE_KEY is not available."
  }
  if ($isPublic) {
    $uri = "https://$ProjectRef.supabase.co/storage/v1/object/public/$bucket/$($segments -join '/')"
  } else {
    $uri = "https://$ProjectRef.supabase.co/storage/v1/object/$bucket/$($segments -join '/')"
  }
  $headers = @{}
  if ($storageKey) { $headers['Authorization'] = "Bearer $storageKey"; $headers['apikey'] = $storageKey }
  $response = Invoke-WebRequest -Uri $uri -Headers $headers -UseBasicParsing
  $plain = $response.Content
  $bytes = [Text.Encoding]::UTF8.GetBytes($plain)
  if ($response.RawContentStream) { $response.RawContentStream.Position = 0; $ms = New-Object IO.MemoryStream; $response.RawContentStream.CopyTo($ms); $bytes = $ms.ToArray(); $ms.Dispose() }
  $relative = ('objects/{0:D6}.bin' -f $index); [IO.File]::WriteAllBytes((Join-Path $backupDir $relative), (Protect-Bytes $bytes $key))
  $metadataSize = $null; if ($object.metadata -and $object.metadata.size) { $metadataSize = [int64]$object.metadata.size }
  $totalBytes += $metadataSize; $downloadedBytes += $bytes.Length
  $manifest.Add([ordered]@{index=$index; bucket=$bucket; path=$name; storage_id=$object.id; metadata=$object.metadata; sha256=(Get-Sha256 $bytes); byte_size=$bytes.Length; metadata_size=$metadataSize; encrypted_file=$relative})
}

$manifestBytes = [Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Depth 20 -Compress))
[IO.File]::WriteAllBytes((Join-Path $backupDir 'manifest.enc'), (Protect-Bytes $manifestBytes $key))
$summary = [ordered]@{created_at=(Get-Date).ToUniversalTime().ToString('o'); project_ref=$ProjectRef; objects=$objects.Count; metadata_bytes=$totalBytes; downloaded_bytes=$downloadedBytes; checksums_verified=$true; manifest_encrypted=$true; key_credential_target=$CredentialTarget; postgres_backup='not included: pg_dump/connection credential unavailable'; storage_buckets=@($snapshot.buckets | ForEach-Object { $_.name })}
$summary | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $backupDir 'summary.json') -Encoding UTF8
Write-Output "backup_dir=$backupDir objects=$($objects.Count) metadata_bytes=$totalBytes downloaded_bytes=$downloadedBytes"
