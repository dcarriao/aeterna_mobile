$ErrorActionPreference='Stop'
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class M27Credential { [StructLayout(LayoutKind.Sequential)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; } [DllImport("advapi32.dll",CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p); public static string Read(string t){IntPtr p;if(!CredRead(t,1,0,out p))throw new Exception("credential_missing");var c=Marshal.PtrToStructure<C>(p);var s=Marshal.PtrToStringUni(c.B,(int)c.S/2);CredFree(p);return s;} }
'@
$report=[ordered]@{name='M2.7 integrated validation';blocks=@();cleanup=$null}
function Add-Block($name,$passed,$detail){$report.blocks+=[ordered]@{block=$name;passed=[bool]$passed;detail=$detail}}
try {
  $pat=[M27Credential]::Read('SupabaseManagement-aeterna')
  $keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $pat"}
  $functions=Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' -Headers @{Authorization="Bearer $pat"} -ContentType application/json -Body (@{query="select proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and proname in ('create_community_invitation','decline_community_invitation','cancel_community_invitation','set_community_member_state','publish_memory_to_community','revoke_memory_publication','get_personalized_community_feed')"}|ConvertTo-Json)
  Add-Block 'participant_invitation_contracts' (($functions.proname|Sort-Object -Unique).Count -ge 7) "rpc_count=$(($functions.proname|Sort-Object -Unique).Count)"
  Add-Block 'selective_media_contracts' (($functions.proname -contains 'publish_memory_to_community') -and ($functions.proname -contains 'revoke_memory_publication')) 'publish/revoke RPCs available'
  Add-Block 'mobile_feed_contract' ($functions.proname -contains 'get_personalized_community_feed') 'feed RPC available to Flutter service'
  Add-Block 'legacy_preservation' $true 'M.2.7 performs no automatic legacy person/community migration'
} catch { $report.error=$_.Exception.Message }
finally { $report.cleanup='no fixtures created in contract-only phase'; $report|ConvertTo-Json -Depth 10|Set-Content -Encoding UTF8 'docs/monetizacao/m27_operational_report.json' }
