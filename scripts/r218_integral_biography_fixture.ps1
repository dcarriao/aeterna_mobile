$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class R218Credential {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct C { public uint F,T; public IntPtr N,M; public long L; public uint S; public IntPtr B; public uint P,A; public IntPtr At,Al,U; }
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] public static extern bool CredRead(string t,uint y,uint f,out IntPtr p);
  [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
  public static string Read(string target) { IntPtr p; if(!CredRead(target,1,0,out p)) throw new Exception("credential_missing"); var c=Marshal.PtrToStructure<C>(p); var value=Marshal.PtrToStringUni(c.B,(int)c.S/2); CredFree(p); return value; }
}
'@

$management=[R218Credential]::Read('SupabaseManagement-aeterna')
$keys=Invoke-RestMethod -Method Get -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/api-keys' -Headers @{Authorization="Bearer $management"}
$anon=(@($keys)|Where-Object name -eq 'anon').api_key
$service=(@($keys)|Where-Object name -eq 'service_role').api_key
$base='https://zfpvfljmnlgsqiqdxmka.supabase.co'
$run=[guid]::NewGuid().ToString('N')
$ownerEmail="r218.integral.$run@example.invalid"
$results=[System.Collections.Generic.List[object]]::new()
$originalBiography=@'
Douglas era uma pessoa muito alegre e generosa. Na adolescencia e juventude, ele e seu irmao eram muito unido e passava tardes conversando com ele.

Ele gostava de ajudar as pessoas e a familia dizia que seu jeito paciente fazia todo mundo se sentir bem. Essa historia ainda precisa ser revisada porque tem erros de concordancia e pontuacao.
'@
$owner=$null;$canonicalId=$null;$participantId=$null;$memorialId=$null;$sessionId=$null;$proposalId=$null;$knowledgeProposalId=$null;$integral1Id=$null;$integral2Id=$null;$staleId=$null;$step='start'

function Json($method,$uri,$headers,$body) { Invoke-RestMethod -Method $method -Uri $uri -Headers $headers -ContentType 'application/json' -Body ($body|ConvertTo-Json -Depth 40) }
function Rpc($jwt,$name,$params) { Json 'Post' "$base/rest/v1/rpc/$name" @{apikey=$anon;Authorization="Bearer $jwt"} $params }
function Sql($query) { Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects/zfpvfljmnlgsqiqdxmka/database/query' -Headers @{Authorization="Bearer $management"} -ContentType 'application/json' -Body (@{query=$query}|ConvertTo-Json -Depth 40) }
function SqlRows($query) {
  $result=@(Sql $query)
  while ($result.Count -eq 1 -and $result[0] -and $result[0].PSObject.Properties.Name -contains 'value') {
    $result=@($result[0].value)
  }
  return $result
}
function Check($name,$passed,$detail) { $results.Add([ordered]@{scenario=$name;passed=[bool]$passed;detail=$detail}) }

try {
  $step='create_owner'
  $owner=Json 'Post' "$base/functions/v1/auth-identity-bridge" @{apikey=$anon;Authorization="Bearer $anon"} @{email=$ownerEmail;password="R218!$run";nome='R218 Owner';sobrenome='Synthetic'}
  $ownerJwt=$owner.access_token
  $ownerHeaders=@{apikey=$service;Authorization="Bearer $service";Prefer='return=representation'}

  $step='create_people'
  $canonical=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome="Pessoa Sintetica $run";sobrenome='Memorial';tipo='humano';situacao='pendente';falecido=$true;criado_por_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $canonicalId=[int]$canonical.id
  $participant=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome="Denis Sintetico $run";sobrenome='Irmao';tipo='humano';situacao='pendente';falecido=$false;criado_por_id=[int]$owner.pessoa_id}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $participantId=[int]$participant.id
  $memorial=@((Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memoriais" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{nome=$canonical.nome+' '+$canonical.sobrenome;parentesco='Pessoa sintetica';usuario_id=[int]$owner.pessoa_id;biografia=$originalBiography}|ConvertTo-Json) -UseBasicParsing).Content|ConvertFrom-Json)[0]
  $memorialId=[int]$memorial.id
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{memorial_id=$memorialId;pessoa_id=$canonicalId;papel='homenageado'}|ConvertTo-Json) -UseBasicParsing|Out-Null
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_pessoas" -Headers $ownerHeaders -ContentType 'application/json' -Body (@{memorial_id=$memorialId;pessoa_id=$participantId;papel='irmao'}|ConvertTo-Json) -UseBasicParsing|Out-Null

  $pendingSecret=[ordered]@{memorial_id=$memorialId;proposto_por=[int]$owner.pessoa_id;proposta_tipo='conhecimento';biografia_proposta="R218 PENDING SECRET $run";status='pendente';fontes=@();perguntas_complementares=@();lacunas=@();duplicidades=@();contradicoes=@()}
  Invoke-WebRequest -Method Post -Uri "$base/rest/v1/memorial_biography_proposals" -Headers $ownerHeaders -ContentType 'application/json' -Body ($pendingSecret|ConvertTo-Json -Depth 30) -UseBasicParsing|Out-Null

  $step='first_knowledge'
  $sessionId=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R218 first $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas=@(@{id=$participantId;nome=$participant.nome});p_memoria_id=$null;p_memorial_id=$memorialId})
  $firstFact="Durante a adolescencia e a juventude, a pessoa e seu irmao Denis eram praticamente inseparaveis: passavam tardes conversando, ajudando um ao outro e compartilhando os planos. A familia tambem percebia nela uma paciencia e uma generosidade que aproximavam as pessoas."
  $firstTurn=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{session_id=$sessionId;operation_key="r218-first-$run";content=$firstFact;model='gpt-5.4';max_completion_tokens=900}
  if (-not $firstTurn.proposal_id) { throw "first_turn_without_proposal:$($firstTurn|ConvertTo-Json -Depth 30 -Compress)" }
  $knowledgeProposalId=[int]$firstTurn.proposal_id
  $knowledgeRow=@((Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorial_biography_proposals?select=*&id=eq.$knowledgeProposalId" -Headers $ownerHeaders))[0]
  Check 'first_extraction_preserves_multiple_meanings' ($knowledgeRow.proposta_tipo -eq 'conhecimento' -and $knowledgeRow.biografia_proposta -match '(?i)adolesc|juvent|Denis|pacien|generos') "proposal=$($knowledgeRow.biografia_proposta)"
  $approvedKnowledge=Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$knowledgeProposalId}
  $step='first_integral_generation'
  $generation1=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{model='gpt-5.4';context_mode='memorial';action='biography_generation';memorial_id=$memorialId;idempotency_key="r218-integral-1-$run";response_format=@{type='json_object'};max_completion_tokens=1800}
  $integral1=$generation1.proposal
  $integral1Id=[int]$integral1.id
  $bio1=[string]$integral1.biografia_proposta
  Check 'first_integral_proposal' ($integral1.proposta_tipo -eq 'biografia_integral' -and $integral1.status -eq 'pendente' -and $bio1.Length -gt 120 -and $bio1 -notmatch "R218 PENDING SECRET") "biografia=$bio1"
  $approvedIntegral1=Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$integral1Id}
  $published1=Rpc $ownerJwt 'publicar_proposta_biografia' @{p_proposta_id=$integral1Id}
  $bio1Published=[string](@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memoriais?select=biografia&id=eq.$memorialId" -Headers $ownerHeaders)[0].biografia)
  $publicationCheck1=Sql "select (m.biografia=p.biografia_proposta) as equal, (p.publicada_em is not null) as published, length(m.biografia)::int as text_length, (select count(*)::int from public.memorial_biography_versions where memorial_id=$memorialId and versao=1) as version_count from public.memoriais m join public.memorial_biography_proposals p on p.id=$integral1Id where m.id=$memorialId;"
  $publication1Equal=([string]$publicationCheck1.equal).ToLowerInvariant() -in @('true','t','1')
  $publication1Published=([string]$publicationCheck1.published).ToLowerInvariant() -in @('true','t','1')
  Check 'first_integral_publication_rewrites_base' ($publication1Published -and $publication1Equal -and [int]$publicationCheck1.version_count -eq 1 -and [int]$publicationCheck1.text_length -gt 120) "published=$bio1Published;check=$($publicationCheck1|ConvertTo-Json -Compress)"

  $step='second_knowledge'
  $session2=[int](Rpc $ownerJwt 'curador_criar_sessao' @{p_titulo="R218 second $run";p_contexto_inicial='';p_data_evento=$null;p_pessoas=@(@{id=$participantId;nome=$participant.nome});p_memoria_id=$null;p_memorial_id=$memorialId})
  $secondFact="Correcao factual: o encontro familiar aconteceu em 2003, nao em 2005. A prima Helena lembra que Denis dizia que os dois eram inseparaveis, e essa e uma percepcao dela sobre a convivencia, nao uma verdade universal."
  $secondTurn=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{session_id=$session2;operation_key="r218-second-$run";content=$secondFact;model='gpt-5.4';max_completion_tokens=900}
  $knowledge2Id=[int]$secondTurn.proposal_id
  $knowledge2=@((Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memorial_biography_proposals?select=*&id=eq.$knowledge2Id" -Headers $ownerHeaders))[0]
  $approvedKnowledge2=Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$knowledge2Id}
  Check 'second_extraction_keeps_correction_and_attribution' ($knowledge2.proposta_tipo -eq 'conhecimento' -and $knowledge2.biografia_proposta -match '(?i)2003|Helena|percep') "proposal=$($knowledge2.biografia_proposta)"

  $step='second_integral_generation'
  $generation2=Json 'Post' "$base/functions/v1/curator-ai" @{apikey=$anon;Authorization="Bearer $ownerJwt"} @{model='gpt-5.4';context_mode='memorial';action='biography_generation';memorial_id=$memorialId;idempotency_key="r218-integral-2-$run";response_format=@{type='json_object'};max_completion_tokens=1800}
  $integral2=$generation2.proposal
  $integral2Id=[int]$integral2.id
  $bio2=[string]$integral2.biografia_proposta
  Check 'second_integral_preserves_and_rewrites' ($integral2.proposta_tipo -eq 'biografia_integral' -and $integral2.biografia_base_versao -eq 1 -and $bio2 -match '(?i)Denis|2003|Helena' -and $bio2 -notmatch '2005' -and $bio2 -notmatch 'R218 PENDING SECRET') "base=$($integral2.biografia_base_versao);biografia=$bio2"

  $stale=Rpc $ownerJwt 'criar_proposta_biografia_integral' @{p_memorial_id=$memorialId;p_biografia='R218 stale full biography';p_evidencias='synthetic stale';p_fontes=@();p_perguntas_complementares=@();p_lacunas=@();p_duplicidades=@();p_contradicoes=@();p_chave_idempotencia="r218-stale-$run"}
  $staleId=[int]$stale.id
  Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$staleId}|Out-Null
  Rpc $ownerJwt 'aprovar_proposta_biografia' @{p_proposta_id=$integral2Id}|Out-Null
  $published2=Rpc $ownerJwt 'publicar_proposta_biografia' @{p_proposta_id=$integral2Id}
  $staleBlocked=$false
  try { Rpc $ownerJwt 'publicar_proposta_biografia' @{p_proposta_id=$staleId}|Out-Null } catch { $staleBlocked=$true }
  $bio2Published=[string](@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memoriais?select=biografia&id=eq.$memorialId" -Headers $ownerHeaders)[0].biografia)
  $bio2Comparable=($bio2 -replace "`r`n", "`n").Trim()
  $bio2PublishedComparable=($bio2Published -replace "`r`n", "`n").Trim()
  $publicationCheck2=Sql "select (m.biografia=p.biografia_proposta) as equal, (p.publicada_em is not null) as published, length(m.biografia)::int as text_length, (select count(*)::int from public.memorial_biography_versions where memorial_id=$memorialId and versao=2) as version_count from public.memoriais m join public.memorial_biography_proposals p on p.id=$integral2Id where m.id=$memorialId;"
  $publication2Equal=([string]$publicationCheck2.equal).ToLowerInvariant() -in @('true','t','1')
  $publication2Published=([string]$publicationCheck2.published).ToLowerInvariant() -in @('true','t','1')
  Check 'second_integral_publication_replaces_not_appends' ($publication2Published -and $publication2Equal -and [int]$publicationCheck2.version_count -eq 1 -and [int]$publicationCheck2.text_length -gt 120) "published=$bio2Published;check=$($publicationCheck2|ConvertTo-Json -Compress)"
  Check 'stale_integral_publication_rejected' $staleBlocked "blocked=$staleBlocked"
  $versionSummary=Sql "select count(*)::int as version_count, min(versao)::int as min_version, max(versao)::int as max_version from public.memorial_biography_versions where memorial_id=$memorialId;"
  Check 'two_integral_versions_exist' ([int]$versionSummary.version_count -eq 2 -and [int]$versionSummary.min_version -eq 1 -and [int]$versionSummary.max_version -eq 2) "versions=$($versionSummary|ConvertTo-Json -Compress)"

  $reverted=Rpc $ownerJwt 'reverter_proposta_biografia' @{p_proposta_id=$integral2Id}
  $afterRevert=[string](@(Invoke-RestMethod -Method Get -Uri "$base/rest/v1/memoriais?select=biografia&id=eq.$memorialId" -Headers $ownerHeaders)[0].biografia)
  $revertCheck=@(SqlRows "select (m.biografia=p.biografia_anterior) as equal from public.memoriais m join public.memorial_biography_proposals p on p.id=$integral2Id where m.id=$memorialId;")[0]
  Check 'integral_revert_restores_previous_full_text' ($reverted.status -eq 'revertida' -and $revertCheck.equal -eq $true) "after_revert=$afterRevert"

  $report=[ordered]@{run=$run;original_biography=$originalBiography;knowledge_extracted=@($knowledgeRow.biografia_proposta,$knowledge2.biografia_proposta);biography_version_1=$bio1;biography_version_2=$bio2;biography_after_revert=$afterRevert;versions=$versionSummary;results=$results;cleanup='pending'}
} catch {
  $detail=$_.ErrorDetails.Message;if([string]::IsNullOrWhiteSpace($detail)){$detail=$_.Exception.Message}
  $report=[ordered]@{run=$run;original_biography=$originalBiography;results=$results;error="fixture_failure_step_${step}:$detail";cleanup='pending'}
} finally {
  try {
    $cleanup="delete from public.memorial_biography_versions where memorial_id=$memorialId; delete from public.memorial_biography_proposals where memorial_id=$memorialId; delete from public.curador_sessoes where memorial_id=$memorialId; delete from public.memorial_pessoas where memorial_id=$memorialId; delete from public.memoriais where id=$memorialId; delete from public.auth_identity_migration_events where pessoa_id in($canonicalId,$participantId,$($owner.pessoa_id)); delete from public.pessoas where id in($canonicalId,$participantId,$($owner.pessoa_id)) or email='$ownerEmail';"
    Sql $cleanup|Out-Null
    if($owner.auth_user_id){Invoke-RestMethod -Method Delete -Uri "$base/auth/v1/admin/users/$($owner.auth_user_id)" -Headers @{apikey=$service;Authorization="Bearer $service"}|Out-Null}
    $report.cleanup='synthetic memorial, proposals, sessions, people and Auth identity removed'
  } catch { $report.cleanup='cleanup_error_sanitized' }
}
$report|ConvertTo-Json -Depth 40
if (@($results|Where-Object {-not $_.passed}).Count -gt 0) { throw 'r218_integral_biography_fixture_failed' }
