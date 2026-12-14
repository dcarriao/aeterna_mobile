import assert from 'node:assert/strict';
import fs from 'node:fs';
import { spawnSync } from 'node:child_process';

if (process.env.R216_FIXTURE_TRANSPORT === 'pooler') {
  if (!process.env.PGPASSWORD) throw new Error('PGPASSWORD=missing');
  const psql = process.env.PSQL_PATH || 'psql';
  const sqlPath = new URL('./fixtures/r216_transactional_fixture.sql', import.meta.url);
  const result = spawnSync(psql, [
    '-h', process.env.PGHOST || 'aws-1-us-west-2.pooler.supabase.com',
    '-p', process.env.PGPORT || '5432',
    '-U', process.env.PGUSER || 'postgres.zfpvfljmnlgsqiqdxmka',
    '-d', process.env.PGDATABASE || 'postgres',
    '-v', 'ON_ERROR_STOP=1', '-X', '-f', '-',
  ], {
    input: fs.readFileSync(sqlPath, 'utf8'),
    encoding: 'utf8',
    env: { ...process.env, PGSSLMODE: 'require' },
  });
  if (result.status !== 0) {
    process.stderr.write(result.stderr || 'pooler_fixture_failed\n');
    process.exit(result.status || 1);
  }
  process.stdout.write(JSON.stringify({ fixture: 'r216_transactional', transport: 'pooler', status: 'ok' }) + '\n');
  process.exit(0);
}

const url = process.env.SUPABASE_URL?.replace(/\/$/, '');
const anonKey = process.env.SUPABASE_ANON_KEY;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !anonKey || !serviceKey) {
  throw new Error('SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are required');
}

const email = `r216.fixture.${Date.now()}@example.com`;
const password = `R216-${Math.random().toString(36).slice(2)}-fixture`;
let authUserId;
let ownerId;
let secondPersonId;
let memorialId;
let invitationId;

async function jsonRequest(path, options = {}, key = anonKey, token = null) {
  const response = await fetch(`${url}${path}`, {
    ...options,
    headers: {
      apikey: key,
      Authorization: `Bearer ${token || key}`,
      'Content-Type': 'application/json',
      ...(options.headers || {}),
    },
  });
  const text = await response.text();
  let body = null;
  try { body = text ? JSON.parse(text) : null; } catch (_) { body = text; }
  if (!response.ok) throw new Error(`${options.method || 'GET'} ${path} ${response.status}: ${JSON.stringify(body)}`);
  return body;
}

async function rest(path, options = {}, token = null, key = serviceKey) {
  return jsonRequest(`/rest/v1${path}`, options, key, token);
}

async function rpc(name, params, token) {
  return rest(`/rpc/${name}`, { method: 'POST', body: JSON.stringify(params) }, token, anonKey);
}

async function cleanup() {
  if (memorialId) {
    await rest(`/memoriais?id=eq.${memorialId}`, { method: 'DELETE' }).catch(() => {});
  }
  if (invitationId) {
    await rest(`/convites_familiares?id=eq.${invitationId}`, { method: 'DELETE' }).catch(() => {});
  }
  if (ownerId && secondPersonId) {
    await rest(`/pessoas_relacionamentos?or=(pessoa_a_id.eq.${ownerId},pessoa_b_id.eq.${ownerId})`, { method: 'DELETE' }).catch(() => {});
    await rest(`/pessoas?id=eq.${secondPersonId}`, { method: 'DELETE' }).catch(() => {});
  }
  if (ownerId) await rest(`/pessoas?id=eq.${ownerId}`, { method: 'DELETE' }).catch(() => {});
  if (authUserId) {
    await jsonRequest(`/auth/v1/admin/users/${authUserId}`, { method: 'DELETE' }, serviceKey).catch(() => {});
  }
}

try {
  const created = await jsonRequest('/auth/v1/admin/users', {
    method: 'POST',
    body: JSON.stringify({ email, password, email_confirm: true }),
  }, serviceKey);
  authUserId = created.id;

  const people = await rest('/pessoas', {
    method: 'POST',
    headers: { Prefer: 'return=representation' },
    body: JSON.stringify({
      nome: 'R216 Fixture Owner',
      sobrenome: 'Synthetic',
      email,
      tipo: 'humano',
      situacao: 'ativo',
      auth_user_id: authUserId,
    }),
  });
  ownerId = people[0].id;

  const session = await jsonRequest('/auth/v1/token?grant_type=password', {
    method: 'POST',
    body: JSON.stringify({ email, password, grant_type: 'password' }),
  });
  const token = session.access_token;

  const second = await rest('/pessoas', {
    method: 'POST',
    headers: { Prefer: 'return=representation' },
    body: JSON.stringify({
      nome: 'R216 Fixture Contact',
      sobrenome: 'Synthetic',
      tipo: 'humano',
      situacao: 'pendente',
      criado_por_id: ownerId,
    }),
  });
  secondPersonId = second[0].id;

  const memorial = await rest('/memoriais', {
    method: 'POST',
    headers: { Prefer: 'return=representation' },
    body: JSON.stringify({
      nome: 'R216 Synthetic Memorial',
      usuario_id: ownerId,
      biografia: 'Biografia original sintética.',
      conversa_curador: JSON.stringify([
        { role: 'user', content: 'A lembrança sintética aconteceu em uma tarde.' },
        { role: 'assistant', content: 'Entendi.' },
      ]),
    }),
  }, token, anonKey);
  memorialId = memorial[0].id;

  const pending = await rpc('curator_memorial_history_pending', { p_memorial_id: memorialId, p_limit: 20 }, token);
  assert.equal(pending.length, 1);
  const sourceKey = pending[0].source_key;

  const extraction = {
    evidencias: 'Fonte sintética controlada.',
    fontes: [sourceKey],
    perguntas_complementares: [],
    lacunas: [],
    duplicidades: [],
    contradicoes: [],
  };
  const first = await rpc('registrar_curator_history_extraction', {
    p_memorial_id: memorialId,
    p_source_key: sourceKey,
    p_source_role: 'user',
    p_source_person_id: ownerId,
    p_fact: 'A tarde sintética foi importante.',
    p_resultado: extraction,
    p_status: 'processado',
  }, token);
  const secondAttempt = await rpc('registrar_curator_history_extraction', {
    p_memorial_id: memorialId,
    p_source_key: sourceKey,
    p_source_role: 'user',
    p_source_person_id: ownerId,
    p_fact: 'Este texto concorrente não pode virar outra proposta.',
    p_resultado: extraction,
    p_status: 'processado',
  }, token);
  assert.equal(secondAttempt.proposal_id, first.proposal_id);
  assert.equal(secondAttempt.already_processed, true);

  const processing = await rest(`/memorial_curator_history_processing?memorial_id=eq.${memorialId}`, {}, token);
  const proposals = await rest(`/memorial_biography_proposals?memorial_id=eq.${memorialId}`, {}, token);
  assert.equal(processing.length, 1);
  assert.equal(proposals.length, 1);

  const beforeApproval = await rest(`/memoriais?id=eq.${memorialId}&select=biografia`, {}, token);
  assert.equal(beforeApproval[0].biografia, 'Biografia original sintética.');
  await rpc('aprovar_proposta_biografia', { p_proposta_id: first.proposal_id }, token);
  const afterApproval = await rest(`/memoriais?id=eq.${memorialId}&select=biografia`, {}, token);
  assert.equal(afterApproval[0].biografia, 'Biografia original sintética.');
  await rpc('publicar_proposta_biografia', { p_proposta_id: first.proposal_id }, token);
  const afterPublication = await rest(`/memoriais?id=eq.${memorialId}&select=biografia`, {}, token);
  assert.match(afterPublication[0].biografia, /A tarde sintética foi importante/);
  await rpc('publicar_proposta_biografia', { p_proposta_id: first.proposal_id }, token);
  const versions = await rest(`/memorial_biography_versions?memorial_id=eq.${memorialId}&order=versao`, {}, token);
  assert.equal(versions.length, 1);
  assert.equal(versions[0].versao, 1);
  await rpc('reverter_proposta_biografia', { p_proposta_id: first.proposal_id }, token);
  const afterRevert = await rest(`/memoriais?id=eq.${memorialId}&select=biografia`, {}, token);
  assert.equal(afterRevert[0].biografia, 'Biografia original sintética.');

  const relationParams = {
    p_pessoa_a_id: ownerId,
    p_pessoa_b_id: secondPersonId,
    p_tipo: 'OUTRO',
    p_tipo_inverso: 'OUTRO',
    p_relacao_a_para_b: 'Conhecido(a)',
    p_relacao_b_para_a: 'Conhecido(a)',
    p_confirmado: true,
  };
  const catalog = await rpc('listar_tipos_relacionamento_autenticado', {}, token);
  assert.ok(catalog.some((item) => item.id === 'OUTRO'));
  const relationResults = await Promise.all([
    rpc('criar_pessoas_relacionamento_transacional', relationParams, token),
    rpc('criar_pessoas_relacionamento_transacional', relationParams, token),
  ]);
  assert.equal(relationResults[0].id_direta, relationResults[1].id_direta);
  assert.equal(relationResults[0].id_inversa, relationResults[1].id_inversa);
  const relations = await rest(`/pessoas_relacionamentos?or=(and(pessoa_a_id.eq.${ownerId},pessoa_b_id.eq.${secondPersonId}),and(pessoa_a_id.eq.${secondPersonId},pessoa_b_id.eq.${ownerId}))`, {}, token);
  assert.equal(relations.length, 2);

  const invitations = await rest('/convites_familiares', {
    method: 'POST',
    headers: { Prefer: 'return=representation' },
    body: JSON.stringify({
      usuario_origem_id: secondPersonId,
      usuario_destino_id: ownerId,
      email_destino: email,
      status: 'pendente',
    }),
  });
  invitationId = invitations[0].id;
  const accepted = await rpc('aceitar_convite_familiar_transacional', { p_convite_id: invitationId }, token);
  assert.equal(accepted.status, 'aceito');
  const familyLinks = await rest(`/vinculos_familiares?or=(and(usuario_id.eq.${ownerId},vinculado_usuario_id.eq.${secondPersonId}),and(usuario_id.eq.${secondPersonId},vinculado_usuario_id.eq.${ownerId}))`, {}, token);
  assert.equal(familyLinks.length, 2);
  await assert.rejects(
    rpc('aceitar_convite_familiar_transacional', { p_convite_id: invitationId }, token),
    /family_invitation_not_pending/,
  );

  console.log(JSON.stringify({ fixture: 'r216_transactional', owner_id: ownerId, memorial_id: memorialId, proposal_id: first.proposal_id, relationship_rows: relations.length, family_link_rows: familyLinks.length, status: 'ok' }));
} finally {
  await cleanup();
}
