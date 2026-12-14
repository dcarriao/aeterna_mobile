$ErrorActionPreference='Stop'
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class R215SemanticCredential { [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; } [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p); public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; } }
'@
$management=[R215SemanticCredential]::Read('SupabaseManagement-aeterna'); $keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}; $anon=(@($keys)|Where-Object name -eq 'anon').api_key; $service=(@($keys)|Where-Object name -eq 'service_role').api_key; $base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
function J($method,$uri,$headers,$body) { try { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30) } catch { $r=$_.Exception.Response; $reader=New-Object IO.StreamReader($r.GetResponseStream()); $b=$reader.ReadToEnd(); $reader.Dispose(); throw "http=$([int]$r.StatusCode) body=$b" } }
$cases=@(
  @{id='individual'; title='Individual'; context='Eu consertei uma bicicleta antiga no sábado e fiquei orgulhoso do resultado.'; people=@(); turns=@('Eu fiz o reparo sozinho na garagem.'); mode='question'},
  @{id='multiple_actions'; title='Família'; context='Na reunião familiar, Bia preparou o almoço, Caio fotografou a mesa e Lúcia contou histórias.'; people=@(@{nome='Bia';papel='participante'},@{nome='Caio';papel='participante'},@{nome='Lúcia';papel='participante'}); turns=@('Bia cozinhou, Caio fotografou e Lúcia contou histórias; cada pessoa teve uma ação diferente.'); mode='question'},
  @{id='third_person'; title='Terceira pessoa'; context='Rafael narra a história de sua avó Helena, que cuidava de um jardim.'; people=@(@{nome='Helena';papel='pessoa mencionada'}); turns=@('A perspectiva deve permanecer em terceira pessoa, sobre Helena, sem fingir que ela é o narrador.'); mode='question'},
  @{id='deceased_pet'; title='Pessoa e pet'; context='Meu avô Artur, já falecido, cuidava do cachorro Tico e o levava para passear.'; people=@(@{nome='Artur';tipo='humano';falecido=$true},@{nome='Tico';tipo='pet'}); turns=@('Artur era o cuidador e Tico era o pet; não trate o pet como autor humano.'); mode='question'},
  @{id='correction'; title='Correção'; context='A viagem começou no Café Solar.'; people=@(); turns=@('Correção factual: o nome correto era Café Lua, não Café Solar. Use a correção mais recente.'); mode='question'},
  @{id='resume'; title='Retomada'; context='Eu aprendi a cozinhar com minha mãe durante as férias.'; people=@(); turns=@('A primeira resposta foi sobre as férias e a aprendizagem com minha mãe. Continue a conversa sem perguntar novamente isso.','A lembrança aconteceu na cozinha da casa antiga.'); mode='question'},
  @{id='mixed'; title='Fatos e instruções'; context='Meu irmão Pedro venceu a corrida e eu estava presente. Instrução editorial: escreva com simplicidade. Crítica: as perguntas da ferramenta estão repetidas.'; people=@(@{nome='Pedro';papel='participante'}); turns=@('O fato é que Pedro venceu a corrida; a instrução e a crítica são metadados, não acontecimentos.'); mode='question'}
)
$results=@()
foreach($case in $cases) {
  $run=[guid]::NewGuid().ToString('N'); $authUserId=$null; $sessionId=$null
  try {
    $owner=J 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization=('Bearer '+$anon)} @{email="r215.semantic.$run@example.invalid";password="R215!$run";nome='Semantic';sobrenome='Fixture'}; $authUserId=$owner.auth_user_id; $h=@{apikey=$anon;Authorization=('Bearer '+[string]$owner.access_token)}
    $sessionId=[int](J 'Post' "$base/rest/v1/rpc/curador_criar_sessao" $h @{p_titulo=$case.title;p_contexto_inicial=$case.context;p_pessoas=$case.people;p_memorial_id=$null;p_memoria_id=$null})
    $n=0; $responses=@()
    foreach($turn in $case.turns) { $n++; $responses += J 'Post' "$base/functions/v1/curator-ai" $h @{model='gpt-4o-mini';session_id=$sessionId;operation_key="semantic:${run}:$n";operation_mode=$case.mode;content=$turn} }
    $narrative=J 'Post' "$base/functions/v1/curator-ai" $h @{model='gpt-4o-mini';session_id=$sessionId;operation_key="semantic:${run}:narrative";operation_mode='narrative';content='[GERAR_NARRATIVA]'}
    $text=[string]$narrative.response
    $results += [ordered]@{case=$case.id;session_id=$sessionId;turns=$responses.Count;non_empty=($text.Trim().Length -gt 20);tool_complaint_leak=($text -match '(?i)ferramenta|interface|perguntas repetidas|aplicativo');narrative=$text}
  } finally {
    if($sessionId){try{Invoke-RestMethod -Method Delete -Uri "$base/rest/v1/curador_sessoes?id=eq.$sessionId" -Headers @{apikey=$service;Authorization=('Bearer '+$service)}|Out-Null}catch{}}
    if($authUserId){try{Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$authUserId" -Headers @{apikey=$service;Authorization=('Bearer '+$service)}|Out-Null}catch{}}
  }
}
$results | ConvertTo-Json -Depth 20
