import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { zipSync, unzipSync } from 'npm:fflate@0.8.2';

const encoder = new TextEncoder();
const decoder = new TextDecoder();
const hash = async (bytes: Uint8Array) => [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map((b) => b.toString(16).padStart(2, '0')).join('');
const b64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));

async function keyFromPassword(password: string, salt: Uint8Array) {
  const base = await crypto.subtle.importKey('raw', encoder.encode(password), 'PBKDF2', false, ['deriveKey']);
  return crypto.subtle.deriveKey({ name: 'PBKDF2', salt, iterations: 210000, hash: 'SHA-256' }, base, { name: 'AES-GCM', length: 256 }, false, ['encrypt']);
}

async function encrypt(bytes: Uint8Array, key: CryptoKey) {
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, key, bytes));
  const result = new Uint8Array(nonce.length + cipher.length); result.set(nonce); result.set(cipher, nonce.length); return result;
}

async function decrypt(bytes: Uint8Array, key: CryptoKey) {
  return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.slice(0, 12) }, key, bytes.slice(12)));
}

serve(async (request) => {
  if (request.method !== 'POST' || !request.headers.get('Authorization')) return new Response('Unauthorized', { status: 401 });
  const { operation_id: operationId, password } = await request.json();
  if (typeof password !== 'string' || password.length < 12) return Response.json({ error: 'password_too_short' }, { status: 400 });
  const url = Deno.env.get('SUPABASE_URL')!;
  const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const userClient = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: request.headers.get('Authorization')! } } });
  const { data: user } = await userClient.auth.getUser();
  if (!user.user) return new Response('Unauthorized', { status: 401 });
  const { data: operation } = await admin.from('account_recovery_operations').select('id,pessoa_id,freeze_operation_id').eq('id', operationId).single();
  if (!operation) return Response.json({ error: 'recovery_operation_not_found' }, { status: 404 });
  const { data: person } = await admin.from('pessoas').select('auth_user_id').eq('id', operation.pessoa_id).single();
  if (!person || person.auth_user_id !== user.user.id) return new Response('Forbidden', { status: 403 });
  const { data: freeze } = await admin.from('account_freeze_operations').select('archive_bucket,archive_path').eq('id', operation.freeze_operation_id).single();
  if (!freeze) return Response.json({ error: 'archive_not_found' }, { status: 404 });
  const masterValue = Deno.env.get('M11_ARCHIVE_MASTER_KEY_B64');
  if (!masterValue) return Response.json({ error: 'archive_key_configuration_missing' }, { status: 500 });
  const source = await admin.storage.from(freeze.archive_bucket).download(freeze.archive_path);
  if (source.error) return Response.json({ error: 'archive_download_failed' }, { status: 500 });
  const archive = unzipSync(new Uint8Array(await source.data.arrayBuffer()));
  const manifest = JSON.parse(decoder.decode(archive['etr/manifest.json']));
  const master = Uint8Array.from(atob(masterValue), (c) => c.charCodeAt(0));
  const external = await crypto.subtle.importKey('raw', master, 'PBKDF2', false, ['deriveKey']);
  const externalKey = await crypto.subtle.deriveKey({ name: 'PBKDF2', salt: Uint8Array.from(atob(manifest.encryption.salt_base64), (c) => c.charCodeAt(0)), iterations: 210000, hash: 'SHA-256' }, external, { name: 'AES-GCM', length: 256 }, false, ['decrypt']);
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const key = await keyFromPassword(password, salt);
  const entries: Record<string, Uint8Array> = {};
  const descriptors: unknown[] = [];
  for (const entry of manifest.entries) {
    const plain = await decrypt(archive[entry.path], externalKey);
    const encrypted = await encrypt(plain, key);
    entries[entry.path] = encrypted;
    descriptors.push({ ...entry, sha256: await hash(encrypted), size: encrypted.length });
  }
  const portableManifest = { ...manifest, archive_id: `portable-${operationId}`, producer: 'aeterna-portable-export', encryption: { mode: 'aes-256-gcm', algorithm: 'AES-256-GCM', key_derivation: 'pbkdf2-sha256', salt_base64: b64(salt), iterations: 210000 }, entries: descriptors };
  const output = zipSync({ 'etr/manifest.json': encoder.encode(JSON.stringify(portableManifest)), ...entries }, { level: 0 });
  const path = `account-freezes/${operation.pessoa_id}/portable/${operationId}-${Date.now()}.etr`;
  const upload = await admin.storage.from('aeterna-freezes').upload(path, output, { contentType: 'application/octet-stream', upsert: false });
  if (upload.error) return Response.json({ error: 'portable_export_upload_failed' }, { status: 500 });
  const signed = await admin.storage.from('aeterna-freezes').createSignedUrl(path, 900);
  return Response.json({ path, archive_sha256: await hash(output), archive_bytes: output.length, signed_url: signed.data?.signedUrl ?? null });
});
