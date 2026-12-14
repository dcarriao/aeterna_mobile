$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R20ProposalCredential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management = [R20ProposalCredential]::Read('SupabaseManagement-aeterna')
$keys = Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{ Authorization="Bearer $management" }
$anon = (@($keys)|Where-Object name -eq 'anon').api_key
$service = (@($keys)|Where-Object name -eq 'service_role').api_key
$base = 'https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run = [guid]::NewGuid().ToString('N')
$ownerEmail = "r20proposal.owner.$run@example.invalid"
$outsiderEmail = "r20proposal.outsider.$run@example.invalid"
$results = [System.Collections.Generic.List[object]]::new()

function Json($method,$uri,$headers,$body) { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30) }
function Rpc($jwt,$name,$params) { Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
function Sql($query) { Json 'Post' 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' @{Authorization="Bearer $management"} @{query=$query} }
function Check($name,$passed,$detail) { $results.Add([ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}) }
function HttpStatus($uri,$headers,$body) { try { return [int](Invoke-WebRequest -Method Post -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 30) -UseBasicParsing).StatusCode } catch { if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }; return -1 } }

$owner=$null;$outsider=$null;$canonicalId=$null;$participantId=$null;$memorialId=$null;$proposalId=$null;$sessionId=$null;$session2Id=$null;$session3Id=$null;$step='start'
try {
  $step='create_owner';$owner=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$ownerEmail;password="R20Proposal!$run";nome='R20 Proposal Owner';sobrenome='Test'}
  $step='create_outsider';$outsider=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$outsiderEmail;password="R20Outsider!$run";nome='R20 Proposal Outsider';sobrenome='Test'}
  $ownerHeaders=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}
  $canonical=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome="R20 Synthetic Person $run";sobrenome='Fixture';tipo='humano';situacao='pendente';falecido=$true;criado_por_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0];$canonicalId=[int]$canonical.id
  $participant=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome="R21 Selected Participant $run";sobrenome='Fixture';tipo='humano';situacao='pendente';falecido=$false;criado_por_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0];$participantId=[int]$participant.id
  $memorial=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memoriais" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome=$canonical.nome+' '+$canonical.sobrenome;parentesco='Pessoa sintética';usuario_id=[int]$owner.pessoa_id;biografia=''}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0];$memorialId=[int]$memorial.id
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{memorial_id=$memorialId;pessoa_id=$canonicalId;papel='homenageado'}|ConvertTo-Json) -UseBasicParsing|Out-Null
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{memorial_id=$memorialId;pessoa_id=$participantId;papel='participante'}|ConvertTo-Json) -UseBasicParsing|Out-Null
  $ownerJwt=$owner.access_token;$outsiderJwt=$outsider.access_token
  $step='create_session';$sessionId=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R20 proposal $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas='[]';p_memoria_id=$null;p_memorial_id=$memorialId})
  $endpoint="$base/functions/v1/curator-ai"
  $authProbeBody=@{session_id=$sessionId;operation_key="auth-probe-$run";content='Apenas uma sonda de autenticação sintética.';model='gpt-5.4';max_completion_tokens=200}
  $missingAuthStatus=HttpStatus $endpoint @{apikey=$anon} $authProbeBody
  $invalidAuthStatus=HttpStatus $endpoint @{apikey=$anon;Authorization='Bearer invalid-token'} $authProbeBody
  $expiredPayload=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"alg":"none","typ":"JWT"}')).TrimEnd('=').Replace('+','-').Replace('/','_')+'.'+[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"sub":"expired-fixture","exp":1}')).TrimEnd('=').Replace('+','-').Replace('/','_')+'.invalid'
  $expiredAuthStatus=HttpStatus $endpoint @{apikey=$anon;Authorization="Bearer $expiredPayload"} $authProbeBody
  $foreignSessionStatus=HttpStatus $endpoint @{apikey=$anon;Authorization="Bearer $outsiderJwt"} $authProbeBody
  Check 'edge_rejects_missing_token' ($missingAuthStatus -eq 401) "status=$missingAuthStatus"
  Check 'edge_rejects_invalid_token' ($invalidAuthStatus -eq 401) "status=$invalidAuthStatus"
  Check 'edge_rejects_expired_token' ($expiredAuthStatus -eq 401) "status=$expiredAuthStatus"
  Check 'edge_rejects_foreign_session' (@(403,409) -contains $foreignSessionStatus) "status=$foreignSessionStatus"
  $fact="A pessoa homenageada construiu uma pequena oficina de madeira no quintal em 1987 e ensinou esse ofício aos sobrinhos; este é um fato novo, explícito e exclusivo desta fixture $run."
  $step='call_curator';try{$curatorResponse=Invoke-WebRequest -Method Post -Uri "$base/functions/v1/curator-ai" -Headers @{apikey=$anon;Authorization="Bearer $ownerJwt"} -ContentType 'application/json' -Body (@{session_id=$sessionId;operation_key="proposal-$run";content=$fact;model='gpt-5.4';max_completion_tokens=900}|ConvertTo-Json) -UseBasicParsing}catch{$response=$_.Exception.Response;$reader=New-Object IO.StreamReader($response.GetResponseStream());$body=$reader.ReadToEnd();throw "curator_http_$([int]$response.StatusCode):$body"}
  $first=$curatorResponse.Content|ConvertFrom-Json
  $proposalId=if($first.proposal_id){[int]$first.proposal_id}else{$null}
  $proposalRows=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorial_biography_proposals?select=id,memorial_id,proposto_por,status,operacao_id,biografia_proposta&memorial_id=eq.$memorialId" -Headers @{apikey=$service;Authorization="Bearer $service"})
  Check 'semantic_proposal_created' ($proposalId -gt 0 -and $proposalRows.Count -eq 1 -and $proposalRows[0].status -eq 'pendente' -and [int]$proposalRows[0].proposto_por -eq [int]$owner.pessoa_id -and [int]$proposalRows[0].memorial_id -eq $memorialId -and $proposalRows[0].biografia_proposta -match 'oficina|1987') "proposal_id=$proposalId;rows=$($proposalRows.Count);state=$($proposalRows[0].status);first=$($first|ConvertTo-Json -Compress)"
  $again=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{session_id=$sessionId;operation_key="proposal-$run";content=$fact;model='gpt-5.4';max_completion_tokens=900}
  $proposalRowsAgain=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorial_biography_proposals?select=id,operacao_id&memorial_id=eq.$memorialId" -Headers @{apikey=$service;Authorization="Bearer $service"})
  Check 'proposal_idempotency' ($again.proposal_id -eq $first.proposal_id -and $proposalRowsAgain.Count -eq 1) "first=$($first.proposal_id);again=$($again.proposal_id);rows=$($proposalRowsAgain.Count)"
  $step='third_party_approval';$blocked=$false;try{if($proposalId -gt 0){Rpc $outsiderJwt 'aprovar_proposta_biografia' @{p_proposta_id=$proposalId}|Out-Null}else{throw 'proposal_not_created'}}catch{$blocked=$true}
  $pending=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorial_biography_proposals?select=status,avaliado_por&id=eq.$proposalId" -Headers @{apikey=$service;Authorization="Bearer $service"})[0]
  Check 'third_party_approval_blocked' ($blocked -and $pending.status -eq 'pendente') "blocked=$blocked;state=$($pending.status)"
  $approved=Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$proposalId}
  Check 'owner_approval' ($approved.status -eq 'aprovada' -and [int]$approved.avaliado_por -eq [int]$owner.pessoa_id) "state=$($approved.status);reviewer=$($approved.avaliado_por)"
  $beforePublish=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memoriais?select=biografia&id=eq.$memorialId" -Headers @{apikey=$service;Authorization="Bearer $service"})[0]
  Check 'approval_does_not_publish' ([string]::IsNullOrWhiteSpace($beforePublish.biografia)) "biografia_before_publish=$($beforePublish.biografia)"
  $integral=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{model='gpt-5.4';context_mode='memorial';action='biography_generation';memorial_id=$memorialId;idempotency_key="integral-$run";response_format=@{type='json_object'};max_completion_tokens=1800}
  $integralId=[int]$integral.proposal.id
  Check 'integral_proposal_created_after_knowledge_approval' ($integral.proposal.proposta_tipo -eq 'biografia_integral' -and $integral.proposal.status -eq 'pendente' -and ([string]$integral.proposal.biografia_proposta).Length -gt 80) "integral_id=$integralId"
  Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$integralId}|Out-Null
  $published=Rpc $ownerJwt 'publicar_proposta_biografia' @{p_proposta_id=$integralId}
  $afterPublish=@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memoriais?select=biografia&id=eq.$memorialId" -Headers @{apikey=$service;Authorization="Bearer $service"})[0]
  $versionSummary=Sql "select count(*)::int as versions from public.memorial_biography_versions where memorial_id=$memorialId and proposta_id=$integralId;"
  Check 'owner_published_narrative_version' ($published.publicada_em -ne $null -and $afterPublish.biografia -match 'oficina|1987' -and [int]$versionSummary.versions -eq 1) "published=$($published.publicada_em);versions=$($versionSummary.versions)"
  $approvedConversation=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{model='gpt-5.4';context_mode='memorial';memorial_id=$memorialId;question='Quais fatos já foram confirmados sobre a pessoa homenageada?';response_format=@{type='json_object'};max_completion_tokens=500}
  $approvedText=[string]$approvedConversation.choices[0].message.content
  Check 'approved_knowledge_used_in_memorial_conversation' ($approvedText -match '(?i)oficina|1987') "response=$approvedText"
  $session2Id=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R20 proposal followup $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas='[]';p_memoria_id=$null;p_memorial_id=$memorialId})
  $context=Rpc $ownerJwt 'curator_sessao_contexto' @{p_sessao_id=$session2Id};$knowledge=@($context.memorial_context.conhecimento_biografico_aprovado)
  $approvedMatches=@($knowledge|Where-Object {$_.id -eq $proposalId -and $_.texto -match 'oficina|1987'})
  Check 'approved_knowledge_in_new_session' ($knowledge.Count -ge 1 -and $approvedMatches.Count -eq 1) "knowledge_count=$($knowledge.Count);proposal_id=$proposalId;knowledge=$($knowledge|ConvertTo-Json -Compress)"
  $qualityId=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R21 quality $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas='[]';p_memoria_id=$null;p_memorial_id=$memorialId})
  $selected=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{session_id=$qualityId;operation_key="selected-$run";content="A pessoa selecionada foi $($participant.nome), que estava comigo nesse momento.";model='gpt-5.4';max_completion_tokens=700}
  Check 'curator_uses_selected_participant' ($selected.response -notmatch '(?i)quem (estava|participou)|quais pessoas') "response=$($selected.response)"
  $critica=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{session_id=$qualityId;operation_key="critica-$run";content='As perguntas da ferramenta estão repetitivas e não gostei da interface; isso é uma crítica ao Curador, não um fato da memória.';model='gpt-5.4';max_completion_tokens=700}
  Check 'curator_excludes_tool_criticism_from_proposal' ($critica.proposal_id -eq $null) "proposal_id=$($critica.proposal_id);response=$($critica.response)"
  $session3Id=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R20 concurrency $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas='[]';p_memoria_id=$null;p_memorial_id=$memorialId})
  $concurrentBody=@{session_id=$session3Id;operation_key="concurrent-$run";content="Fato concorrente inédito da fixture ${run}: a pessoa homenageada restaurou um relógio antigo em 1991.";model='gpt-5.4';max_completion_tokens=500}|ConvertTo-Json
  $job={param($url,$key,$jwt,$body) try { Invoke-WebRequest -Method Post -Uri $url -Headers @{apikey=$key;Authorization="Bearer $jwt"} -ContentType 'application/json' -Body $body -UseBasicParsing | Select-Object StatusCode,Content } catch { [ordered]@{StatusCode=[int]$_.Exception.Response.StatusCode;Content='request_failed'} }}
  $j1=Start-Job -ScriptBlock $job -ArgumentList "$base/functions/v1/curator-ai",$anon,$ownerJwt,$concurrentBody;$j2=Start-Job -ScriptBlock $job -ArgumentList "$base/functions/v1/curator-ai",$anon,$ownerJwt,$concurrentBody;Wait-Job $j1,$j2|Out-Null;$concurrentResponses=@(Receive-Job $j1),(Receive-Job $j2);Remove-Job $j1,$j2 -Force
  $opSummary=Sql "select count(*)::int as operations,count(distinct chave_idempotencia)::int as keys from public.curador_operacoes where sessao_id=$session3Id;"; $msgSummary=Sql "select count(*) filter(where role='user')::int as users,count(*) filter(where role='assistant')::int as assistants from public.curador_mensagens where sessao_id=$session3Id;"
  Check 'same_operation_concurrency' ($opSummary.operations -eq 1 -and $opSummary.keys -eq 1 -and $msgSummary.users -eq 1 -and $msgSummary.assistants -eq 1) "operations=$($opSummary.operations);keys=$($opSummary.keys);users=$($msgSummary.users);assistants=$($msgSummary.assistants);responses=$($concurrentResponses|ConvertTo-Json -Compress)"
  $result=[ordered]@{run=$run;memorial_id=$memorialId;proposal_id=$proposalId;results=$results;cleanup='pending'}
} catch {
  $detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message};if($curatorResponse){$detail="http=$($curatorResponse.StatusCode);body=$($curatorResponse.Content)"}
  $result=[ordered]@{run=$run;memorial_id=$memorialId;proposal_id=$proposalId;results=$results;error="fixture_failure_step_${step}:$detail";cleanup='pending'}
} finally {
  try {
    $cleanup="delete from public.auth_identity_migration_events where pessoa_id in(select id from public.pessoas where email in('$ownerEmail','$outsiderEmail')); delete from public.memorial_biography_proposals where memorial_id=$memorialId; delete from public.curador_sessoes where memorial_id=$memorialId; delete from public.memorial_pessoas where memorial_id=$memorialId; delete from public.memoriais where id=$memorialId; delete from public.pessoas where id in($canonicalId,$participantId) or email in('$ownerEmail','$outsiderEmail');"
    Sql $cleanup|Out-Null
    foreach($email in @($ownerEmail,$outsiderEmail)){$users=Sql "select id from auth.users where email='$email'";foreach($user in @($users)){try{Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($user.id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}catch{}}}
    $result.cleanup='fixture memorial, proposal, sessions, people and Auth identities removed'
  } catch { $result.cleanup='cleanup_error_sanitized' }
}
$result|ConvertTo-Json -Depth 30
