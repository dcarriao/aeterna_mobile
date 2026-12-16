// M.2.1.B - controlled legacy-to-Supabase-Auth transition.
// Deploy only after the additive identity migration and secrets are approved.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const jsonHeaders = {
  'Content-Type': 'application/json',
  'Cache-Control': 'no-store',
};
const allowedOrigins = new Set([
  'http://127.0.0.1:5173',
  'http://localhost:5173',
]);
const allowedCorsHeaders = 'authorization, x-client-info, apikey, content-type, x-supabase-api-version';
const genericFailure = { error: 'authentication_failed' };

Deno.serve(async (req) => {
  const origin = req.headers.get('Origin');
  if (origin && !allowedOrigins.has(origin)) {
    return jsonResponse({ error: 'origin_not_allowed' }, 403);
  }
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders(origin) });
  }
  if (req.method !== 'POST') return jsonResponse('Method not allowed', 405);

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const bridgeKey = Deno.env.get('AUTH_BRIDGE_HMAC_KEY');
  if (!url || !serviceKey || !anonKey || !bridgeKey) {
    return jsonResponse({ error: 'service_unavailable' }, 503, origin);
  }

  let body: { email?: unknown; password?: unknown; nome?: unknown; sobrenome?: unknown };
  try {
    body = await req.json();
  } catch (_) {
    return jsonResponse(genericFailure, 401, origin);
  }

  const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
  const password = typeof body.password === 'string' ? body.password : '';
  const nome = typeof body.nome === 'string' ? body.nome.trim() : '';
  const sobrenome = typeof body.sobrenome === 'string' ? body.sobrenome.trim() : '';
  if (!email || email.length > 320 || !password || password.length > 1024) {
    return jsonResponse(genericFailure, 401, origin);
  }

  const service = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  // The edge gateway is the place for IP/global throttling. This application
  // rate limit is keyed only by a protected email digest so a client cannot
  // bypass it by forging forwarding headers.
  const digest = await hmacHex(bridgeKey, email);
  const { data: allowed, error: rateError } = await service.rpc('auth_bridge_consume_attempt', {
    p_key_hmac: digest,
    p_window_seconds: 900,
    p_max_attempts: 10,
  });
  if (rateError || allowed !== true) {
    await audit(service, null, 'rate_limited', 'rejected', digest, null, 'rate_limited');
    return jsonResponse(genericFailure, 401, origin);
  }

  const { data: rows, error: peopleError } = await service
    .from('pessoas')
    .select('id, auth_user_id, senha_hash, salt, tipo, situacao, falecido')
    .eq('email', email)
    .is('merged_into_id', null)
    .limit(2);
  if (peopleError || !rows || rows.length > 1) {
    await audit(service, null, 'legacy_login', 'rejected', digest, null, 'generic_failure');
    return jsonResponse(genericFailure, 401, origin);
  }

  if (rows.length === 0) {
    if (!nome || nome.length > 120 || sobrenome.length > 120) {
      await audit(service, null, 'legacy_login', 'rejected', digest, null, 'generic_failure');
      return jsonResponse(genericFailure, 401, origin);
    }
    const { data: created, error: createError } = await service.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    });
    if (createError || !created.user) {
      await audit(service, null, 'identity_link', 'failed', digest, null, 'account_create_failed');
      return jsonResponse({ error: 'service_unavailable' }, 503, origin);
    }
    const { data: inserted, error: insertError } = await service
      .from('pessoas')
      .insert({
        nome,
        sobrenome,
        email,
        tipo: 'humano',
        situacao: 'ativo',
        auth_user_id: created.user.id,
      })
      .select('id')
      .single();
    if (insertError || !inserted) {
      await service.auth.admin.deleteUser(created.user.id);
      await audit(service, null, 'identity_link', 'failed', digest, created.user.id, 'account_link_failed');
      return jsonResponse({ error: 'service_unavailable' }, 503, origin);
    }
    await audit(service, inserted.id, 'identity_link', 'success', digest, created.user.id, null);
    return await issueSession(service, url, anonKey, email, password, inserted.id, created.user.id, digest, origin);
  }

  const person = rows[0] as {
    id: number; auth_user_id: string | null; senha_hash: string | null;
    salt: string | null; tipo: string; situacao: string; falecido: boolean;
  };
  if (person.tipo !== 'humano') {
    await audit(service, person.id, 'legacy_login', 'rejected', digest, person.auth_user_id, 'generic_failure');
    return jsonResponse(genericFailure, 401, origin);
  }
  const hasLegacyCredential = Boolean(person.senha_hash && person.salt);
  if (person.falecido || person.situacao === 'inativo' ||
      (person.situacao !== 'ativo' && hasLegacyCredential)) {
    await audit(service, person.id, 'legacy_login', 'rejected', digest, person.auth_user_id, 'generic_failure');
    return jsonResponse(genericFailure, 401, origin);
  }
  let authUserId = person.auth_user_id;

  if (hasLegacyCredential) {
    const calculated = await sha256Hex(`${password}${person.salt}`);
    if (!constantTimeEqual(calculated, person.senha_hash!)) {
      await audit(service, person.id, 'legacy_login', 'rejected', digest, authUserId, 'invalid_credentials');
      return jsonResponse(genericFailure, 401, origin);
    }

    if (authUserId) {
      const { error } = await service.auth.admin.updateUserById(authUserId, { password });
      if (error) {
        await audit(service, person.id, 'identity_link', 'failed', digest, authUserId, 'auth_password_sync_failed');
        return jsonResponse({ error: 'service_unavailable' }, 503, origin);
      }
    } else {
      const { data: created, error } = await service.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });
      if (error || !created.user) {
        await audit(service, person.id, 'identity_link', 'failed', digest, null, 'auth_user_create_failed');
        return jsonResponse({ error: 'service_unavailable' }, 503, origin);
      }
      authUserId = created.user.id;
      const { error: linkError } = await service
        .from('pessoas')
        .update({ auth_user_id: authUserId })
        .eq('id', person.id)
        .is('auth_user_id', null);
      if (linkError) {
        await service.auth.admin.deleteUser(authUserId);
        await audit(service, person.id, 'identity_link', 'failed', digest, authUserId, 'identity_link_conflict');
        return jsonResponse({ error: 'service_unavailable' }, 503, origin);
      }
    }
  }

  if (!authUserId) {
    const { data: created, error } = await service.auth.admin.createUser({ email, password, email_confirm: true });
    if (error || !created.user) {
      await audit(service, person.id, 'identity_link', 'failed', digest, null, 'auth_user_create_failed');
      return jsonResponse({ error: 'service_unavailable' }, 503, origin);
    }
    authUserId = created.user.id;
    const { error: linkError } = await service.from('pessoas').update({ auth_user_id: authUserId, situacao: 'ativo' }).eq('id', person.id).is('auth_user_id', null);
    if (linkError) {
      await service.auth.admin.deleteUser(authUserId);
      await audit(service, person.id, 'identity_link', 'failed', digest, authUserId, 'identity_link_conflict');
      return jsonResponse({ error: 'service_unavailable' }, 503, origin);
    }
  }

  return await issueSession(service, url, anonKey, email, password, person.id, authUserId, digest, origin);
});

async function issueSession(service: ReturnType<typeof createClient>, url: string, anonKey: string, email: string, password: string, pessoaId: number, authUserId: string, digest: string, origin: string | null): Promise<Response> {
  const publicClient = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: session, error: signInError } = await publicClient.auth.signInWithPassword({ email, password });
  if (signInError || !session.session || !session.user || session.user.id !== authUserId) {
    await audit(service, pessoaId, 'auth_login', 'rejected', digest, authUserId, 'auth_login_failed');
    return jsonResponse(genericFailure, 401, origin);
  }
  await audit(service, pessoaId, 'auth_login', 'success', digest, authUserId, null);
  return jsonResponse({
    access_token: session.session.access_token,
    refresh_token: session.session.refresh_token,
    expires_in: session.session.expires_in,
    token_type: session.session.token_type,
    user_id: session.user.id,
    pessoa_id: pessoaId,
  }, 200, origin);
}

function corsHeaders(origin: string | null): Headers {
  const headers = new Headers(jsonHeaders);
  if (origin && allowedOrigins.has(origin)) {
    headers.set('Access-Control-Allow-Origin', origin);
    headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
    headers.set('Access-Control-Allow-Headers', allowedCorsHeaders);
    headers.set('Access-Control-Max-Age', '86400');
    headers.set('Vary', 'Origin');
  }
  return headers;
}

function jsonResponse(body: unknown, status: number, origin: string | null = null): Response {
  return new Response(typeof body === 'string' ? body : JSON.stringify(body), {
    status,
    headers: corsHeaders(origin),
  });
}

async function audit(client: ReturnType<typeof createClient>, pessoaId: number | null, eventType: string, status: string, emailHmac: string, authUserId: string | null, errorCode: string | null) {
  await client.from('auth_identity_migration_events').insert({
    pessoa_id: pessoaId,
    event_type: eventType,
    status,
    email_hmac: emailHmac,
    auth_user_id: authUserId,
    error_code: errorCode,
    metadata: {},
  });
}

async function hmacHex(key: string, value: string): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey('raw', new TextEncoder().encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const bytes = new Uint8Array(await crypto.subtle.sign('HMAC', cryptoKey, new TextEncoder().encode(value)));
  return [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function sha256Hex(value: string): Promise<string> {
  const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)));
  return [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function constantTimeEqual(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let result = 0;
  for (let i = 0; i < left.length; i++) result |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return result === 0;
}
