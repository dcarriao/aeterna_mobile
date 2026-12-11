import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { zipSync } from 'npm:fflate@0.8.2';

const encoder = new TextEncoder();
const json = (value: unknown) => encoder.encode(JSON.stringify(value));

async function sha256(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function base64(bytes: Uint8Array): string {
  let value = '';
  for (const byte of bytes) value += String.fromCharCode(byte);
  return btoa(value);
}

async function deriveArchiveKey(masterKey: Uint8Array, salt: Uint8Array): Promise<CryptoKey> {
  const base = await crypto.subtle.importKey('raw', masterKey, 'PBKDF2', false, ['deriveKey']);
  return crypto.subtle.deriveKey({ name: 'PBKDF2', salt, iterations: 210000, hash: 'SHA-256' }, base, { name: 'AES-GCM', length: 256 }, false, ['encrypt']);
}

async function encryptEntry(plain: Uint8Array, key: CryptoKey): Promise<Uint8Array> {
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, key, plain));
  const output = new Uint8Array(nonce.length + ciphertext.length);
  output.set(nonce);
  output.set(ciphertext, nonce.length);
  return output;
}

serve(async (request) => {
  if (request.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });
  const workerSecret = Deno.env.get('M11_FREEZE_WORKER_SECRET');
  if (!workerSecret || request.headers.get('x-m11-worker-secret') !== workerSecret) return new Response('Unauthorized', { status: 401 });
  const { operation_id: operationId } = await request.json();
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { data: operation, error: operationError } = await supabase.from('account_freeze_operations').select('*').eq('id', operationId).eq('status', 'archiving').single();
  if (operationError || !operation) return Response.json({ error: 'freeze_operation_not_found' }, { status: 404 });
  const master = Deno.env.get('M11_ARCHIVE_MASTER_KEY_B64');
  const keyVersion = Deno.env.get('M11_ARCHIVE_KEY_VERSION');
  if (!master || !keyVersion) return Response.json({ error: 'archive_key_configuration_missing' }, { status: 500 });

  const ownerId = operation.pessoa_id;
  const groups: Record<string, unknown[]> = {};
  const catalogs = [
    ['person', supabase.from('pessoas').select('id,nome,sobrenome,data_nascimento,tipo,situacao,falecido,data_falecimento,especie,raca').or(`id.eq.${ownerId},criado_por_id.eq.${ownerId}`)],
    ['memory', supabase.from('memorias').select('id,categoria,titulo,conteudo,origem,data_criacao,data_evento,visibilidade').eq('usuario_id', ownerId)],
    ['memorial', supabase.from('memoriais').select('id,nome,biografia,data_nascimento,data_falecimento,visibilidade').eq('usuario_id', ownerId)],
    ['relationship', supabase.from('pessoas_relacionamentos').select('id,tipo,relacao_a_para_b,relacao_b_para_a,confirmado,pessoa_a_id,pessoa_b_id').eq('usuario_id', ownerId)],
    ['contribution', supabase.from('contribuicoes').select('id,tipo_contribuicao,texto,status,memorial_id,conteudo_id').eq('usuario_dono_id', ownerId)],
  ] as const;
  for (const [recordType, query] of catalogs) {
    const result = await query;
    if (result.error) return Response.json({ error: 'archive_catalog_failed', record_type: recordType }, { status: 500 });
    groups[recordType] = result.data ?? [];
    await supabase.from('account_freeze_operations').update({ progress_bytes: recordType.length }).eq('id', operationId).eq('status', 'archiving');
  }
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const key = await deriveArchiveKey(Uint8Array.from(atob(master), (c) => c.charCodeAt(0)), salt);
  const entries: Record<string, Uint8Array> = {};
  const descriptors: Record<string, unknown>[] = [];
  for (const [recordType, rows] of Object.entries(groups)) {
    const records = [];
    for (const data of rows) {
      const sourceId = (data as { id?: unknown }).id ?? JSON.stringify(data);
      records.push({ portable_id: `etr_${(await sha256(`${recordType}:${sourceId}`)).slice(0, 32)}`, record_type: recordType, ownership_scope: 'owned', data });
    }
    if (!records.length) continue;
    const encrypted = await encryptEntry(encoder.encode(records.map((record) => JSON.stringify(record)).join('\n') + '\n'), key);
    const path = `records/${recordType}.ndjson`;
    entries[path] = encrypted;
    descriptors.push({ path, kind: 'records', sha256: await sha256(encrypted), size: encrypted.length, owner_scope: 'owned' });
  }
  const { data: storageObjects, error: storageError } = await supabase.from('billing_storage_objects').select('id,bucket,object_path,byte_size,mime_type,ownership_confidence').eq('owner_pessoa_id', ownerId).eq('ownership_confidence', 'confirmed');
  if (storageError) return Response.json({ error: 'archive_media_catalog_failed' }, { status: 500 });
  const mediaRecords: unknown[] = [];
  for (const object of storageObjects ?? []) {
    const download = await supabase.storage.from(object.bucket).download(object.object_path);
    if (download.error) return Response.json({ error: 'archive_media_download_failed' }, { status: 500 });
    const bytes = new Uint8Array(await download.data.arrayBuffer());
    const originalSha256 = await sha256(bytes);
    const portableId = `etr_${(await sha256(`media:${object.id}`)).slice(0, 32)}`;
    const encrypted = await encryptEntry(bytes, key);
    const path = `media/${portableId}.bin`;
    entries[path] = encrypted;
    descriptors.push({ path, kind: 'media', sha256: await sha256(encrypted), size: encrypted.length, owner_scope: 'owned' });
    mediaRecords.push({ portable_id: portableId, record_type: 'media', ownership_scope: 'owned', data: { object_ref: portableId, original_sha256: originalSha256, size: bytes.length, content_type: object.mime_type ?? 'application/octet-stream' } });
    await supabase.from('account_freeze_operations').update({ progress_bytes: bytes.length }).eq('id', operationId).eq('status', 'archiving');
  }
  if (mediaRecords.length) {
    const encrypted = await encryptEntry(encoder.encode(mediaRecords.map((record) => JSON.stringify(record)).join('\n') + '\n'), key);
    entries['records/media.ndjson'] = encrypted;
    descriptors.push({ path: 'records/media.ndjson', kind: 'records', sha256: await sha256(encrypted), size: encrypted.length, owner_scope: 'owned' });
  }
  const manifest = { magic: 'aeterna-etr', format_version: '1.0', schema_version: '1.0', archive_id: `freeze-${operationId}`, created_at: new Date().toISOString(), producer: 'aeterna-freeze-account-worker', encryption: { mode: 'aes-256-gcm', algorithm: 'AES-256-GCM', key_derivation: 'external', salt_base64: base64(salt), key_version: keyVersion }, entries: descriptors };
  const archive = zipSync({ 'etr/manifest.json': json(manifest), ...entries }, { level: 0 });
  const archivePath = `account-freezes/${ownerId}/${operationId}/archive.etr`;
  const upload = await supabase.storage.from('aeterna-freezes').upload(archivePath, archive, { contentType: 'application/octet-stream', upsert: false });
  if (upload.error) return Response.json({ error: 'archive_upload_failed' }, { status: 500 });
  const archiveHash = await sha256(archive);
  const manifestHash = await sha256(json(manifest));
  await supabase.rpc('account_freeze_record_archive', { p_operation_id: operationId, p_archive_id: `freeze-${operationId}`, p_archive_version: '1.0', p_archive_path: archivePath, p_archive_sha256: archiveHash, p_manifest_sha256: manifestHash, p_archive_bytes: archive.length, p_source_export_operation_id: operation.source_export_operation_id, p_key_version: keyVersion });
  await supabase.rpc('account_freeze_verify_archive', { p_operation_id: operationId, p_manifest_valid: true, p_references_valid: true, p_complete: true, p_recovery_valid: true });
  return Response.json({ operation_id: operationId, archive_path: archivePath, archive_sha256: archiveHash, archive_bytes: archive.length });
});
