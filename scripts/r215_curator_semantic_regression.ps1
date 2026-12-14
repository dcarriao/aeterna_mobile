$ErrorActionPreference='Stop'
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class R215SemanticCredential { [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; } [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p); public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; } }
'@
$management=[R215SemanticCredential]::Read('SupabaseManagement-aeterna'); $keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}; $anon=(@($keys)|Where-Object name -eq 'anon').api_key; $service=(@($keys)|Where-Object name -eq 'service_role').api_key; $base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
function J($method,$uri,$headers,$body) { try { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30) } catch { $r=$_.Exception.Response; $reader=New-Object IO.StreamReader($r.GetResponseStream()); $b=$reader.ReadToEnd(); $reader.Dispose(); throw "http=$([int]$r.StatusCode) body=$b" } }
$cases=@(
  @{id='individual'; title='Individual'; context='Eu consertei uma bicicleta antiga no sábado e fiquei orgulhoso do resultado.'; people=@(); turns=@('Eu fiz o reparo sozinho na garagem.'); mode='question'; perspective='first'; required=@('bicicleta','sábado','orgulho')},
  @{id='multiple_actions'; title='Família'; context='Na reunião familiar, Bia preparou o almoço, Caio fotografou a mesa e Lúcia contou histórias.'; people=@(@{nome='Bia';papel='participante'},@{nome='Caio';papel='participante'},@{nome='Lúcia';papel='participante'}); turns=@('Bia cozinhou, Caio fotografou e Lúcia contou histórias; cada pessoa teve uma ação diferente.'); mode='question'; required=@('Bia','Caio','Lúcia'); forbidden=@('Bia fotografou','Caio preparou','Lúcia preparou')},
  @{id='third_person'; title='Terceira pessoa'; context='Rafael narra a história de sua avó Helena, que cuidava de um jardim.'; people=@(@{nome='Helena';papel='pessoa mencionada'}); turns=@('A perspectiva deve permanecer em terceira pessoa, sobre Helena, sem fingir que ela é o narrador.'); mode='question'; required=@('Helena'); forbidden=@('eu sou Helena','eu sou Rafael')},
  @{id='deceased_pet'; title='Pessoa e pet'; context='Meu avô Artur, já falecido, cuidava do cachorro Tico e o levava para passear.'; people=@(@{nome='Artur';tipo='humano';falecido=$true},@{nome='Tico';tipo='pet'}); turns=@('Artur era o cuidador e Tico era o pet; não trate o pet como autor humano.'); mode='question'; required=@('Artur','Tico'); forbidden=@('eu sou Tico','Tico cuidava de Artur')},
  @{id='correction'; title='Correção'; context='A viagem começou no Café Solar.'; people=@(); turns=@('Na verdade, o nome correto era Café Lua, não Café Solar.'); mode='question'; required=@('Café Lua'); forbidden=@('Café Solar')},
  @{id='resume'; title='Retomada'; context='Eu aprendi a cozinhar com minha mãe durante as férias.'; people=@(); turns=@('A primeira resposta foi sobre as férias e a aprendizagem com minha mãe. Continue a conversa sem perguntar novamente isso.','A lembrança aconteceu na cozinha da casa antiga.'); mode='question'; required=@('cozinha','mãe'); forbidden=@('quem ensinou','quando aconteceu')},
  @{id='mixed'; title='Fatos e instruções'; context='Meu irmão Pedro venceu a corrida e eu estava presente. As perguntas anteriores não ajudaram.'; people=@(@{nome='Pedro';papel='participante'}); turns=@('Pedro venceu a corrida e eu estava presente. Não quero transformar a crítica às perguntas em parte da lembrança.'); mode='question'; required=@('Pedro','corrida'); forbidden=@('ferramenta','interface','perguntas repetidas')},
  @{id='irony_morumbi'; title='Morumbi'; context='No Morumbi, assistimos a uma partida do São Paulo e guardo essa lembrança com carinho.'; people=@(); turns=@('Você acha que eu deveria assistir ao São Paulo no Morumbi algum dia? Claro, porque o São Paulo quase nunca joga no Morumbi.'); mode='question'; perspective='first'; required=@('Morumbi','São Paulo'); forbidden=@('quase nunca','raridade','raro','ansiedade','entusiasmo')},
  @{id='rhetorical_question'; title='Pergunta retórica'; context='Naquele domingo, a família se reuniu para almoçar.'; people=@(); turns=@('Quem diria que um almoço simples ficaria na memória?'); mode='question'; required=@('domingo','almoço'); forbidden=@('quem diria que aconteceu')},
  @{id='point_not_habit'; title='Acontecimento pontual'; context='No domingo, Raul levou Tico para passear pela primeira vez.'; people=@(@{nome='Raul';papel='participante'},@{nome='Tico';tipo='pet';papel='participante'}); turns=@('Foi um momento específico; não sei dizer se isso virou um hábito.'); mode='question'; required=@('domingo','Raul','Tico'); forbidden=@('sempre','todos os dias','frequentemente','habitualmente')},
  @{id='physical_distinct'; title='Características distintas'; context='Bia tem cabelos cacheados e Caio usa óculos redondos. Na fotografia, Caio aparece ao lado da mesa.'; people=@(@{nome='Bia';papel='participante'},@{nome='Caio';papel='participante'}); turns=@('Bia preparou o almoço e Caio fotografou a mesa.'); mode='question'; required=@('Bia','Caio'); forbidden=@('Bia usa óculos','Caio tem cabelos cacheados')},
  @{id='voluntary_end'; title='Encerramento'; context='Eu guardei uma carta na gaveta azul.'; people=@(); turns=@('Não me lembro de mais detalhes e prefiro encerrar por aqui.'); mode='question'; required=@('carta','gaveta'); forbidden=@('o que aconteceu depois','quem estava','?')}
)
$results=@()
foreach($case in $cases) {
  $run=[guid]::NewGuid().ToString('N'); $authUserId=$null; $sessionId=$null
  try {
    $owner=J 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization=('Bearer '+$anon)} @{email="r215.semantic.$run@example.invalid";password="R215!$run";nome='Semantic';sobrenome='Fixture'}; $authUserId=$owner.auth_user_id; $h=@{apikey=$anon;Authorization=('Bearer '+[string]$owner.access_token)}
    $sessionId=[int](J 'Post' "$base/rest/v1/rpc/curador_criar_sessao" $h @{p_titulo=$case.title;p_contexto_inicial=$case.context;p_pessoas=$case.people;p_memorial_id=$null;p_memoria_id=$null})
    $n=0; $responses=@()
     foreach($turn in $case.turns) { $n++; $responses += J 'Post' "$base/functions/v1/curator-ai" $h @{model='gpt-5.4';session_id=$sessionId;operation_key="semantic:${run}:$n";operation_mode=$case.mode;content=$turn} }
     $narrative=J 'Post' "$base/functions/v1/curator-ai" $h @{model='gpt-5.4';session_id=$sessionId;operation_key="semantic:${run}:narrative";operation_mode='narrative';content='[GERAR_NARRATIVA]'}
     $text=[string]$narrative.response
     $lower=$text.ToLowerInvariant()
     $requiredMissing=@($case.required|Where-Object {$_ -and -not $lower.Contains($_.ToLowerInvariant())})
     $forbiddenPresent=@($case.forbidden|Where-Object {$_ -and $lower.Contains($_.ToLowerInvariant())})
     $toolComplaintLeak=($text -match '(?i)ferramenta|interface|perguntas repetidas|aplicativo')
     $perspectiveFailure=($case.perspective -eq 'first' -and $text -notmatch '(?i)\b(eu|nós|meu|minha|comigo|assistimos|guardo)\b')
     $passed=($text.Trim().Length -gt 20 -and -not $toolComplaintLeak -and $requiredMissing.Count -eq 0 -and $forbiddenPresent.Count -eq 0 -and -not $perspectiveFailure)
     $results += [ordered]@{case=$case.id;session_id=$sessionId;turns=$responses.Count;passed=$passed;non_empty=($text.Trim().Length -gt 20);required_missing=$requiredMissing;forbidden_present=$forbiddenPresent;perspective_failure=$perspectiveFailure;tool_complaint_leak=$toolComplaintLeak;narrative=$text}
  } finally {
    if($sessionId){try{Invoke-RestMethod -Method Delete -Uri "$base/rest/v1/curador_sessoes?id=eq.$sessionId" -Headers @{apikey=$service;Authorization=('Bearer '+$service)}|Out-Null}catch{}}
    if($authUserId){try{Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$authUserId" -Headers @{apikey=$service;Authorization=('Bearer '+$service)}|Out-Null}catch{}}
  }
}
 $results | ConvertTo-Json -Depth 20
 if (@($results|Where-Object {-not $_.passed}).Count -gt 0) { throw 'semantic_regression_failed' }
