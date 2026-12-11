import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { unzipSync } from 'npm:fflate@0.8.2';

const decoder = new TextDecoder();
const enc = new TextEncoder();

async function decryptEntry(bytes: Uint8Array, master: Uint8Array, salt: Uint8Array): Promise<Uint8Array> {
  const base = await crypto.subtle.importKey('raw', master, 'PBKDF2', false, ['deriveKey']);
  const key = await crypto.subtle.deriveKey({ name: 'PBKDF2', salt, iterations: 210000, hash: 'SHA-256' }, base, { name: 'AES-GCM', length: 256 }, false, ['decrypt']);
  return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.slice(0, 12) }, key, bytes.slice(12)));
}

serve(async (request) => {
  if (request.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });
  const authHeader = request.headers.get('Authorization');
  if (!authHeader) return new Response('Unauthorized', { status: 401 });
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { operation_id: operationId } = await request.json();
  const { data: operation, error } = await supabase.from('account_recovery_operations').select('id,freeze_operation_id,status').eq('id', operationId).single();
  if (error || !operation) return Response.json({ error: 'recovery_operation_not_found' }, { status: 404 });
  const { data: freeze } = await supabase.from('account_freeze_operations').select('archive_bucket,archive_path').eq('id', operation.freeze_operation_id).single();
  if (!freeze) return Response.json({ error: 'freeze_archive_not_found' }, { status: 404 });
  const masterValue = Deno.env.get('M11_ARCHIVE_MASTER_KEY_B64');
  if (!masterValue) return Response.json({ error: 'archive_key_configuration_missing' }, { status: 500 });
  const download = await supabase.storage.from(freeze.archive_bucket).download(freeze.archive_path);
  if (download.error) return Response.json({ error: 'archive_download_failed' }, { status: 500 });
  const archive = unzipSync(new Uint8Array(await download.data.arrayBuffer()));
  const manifest = JSON.parse(decoder.decode(archive['etr/manifest.json'])) as { encryption: { salt_base64: string }; entries: { path: string }[] };
  const master = Uint8Array.from(atob(masterValue), (char) => char.charCodeAt(0));
  const salt = Uint8Array.from(atob(manifest.encryption.salt_base64), (char) => char.charCodeAt(0));
  for (const entry of manifest.entries) {
    const plain = await decryptEntry(archive[entry.path], master, salt);
    if (entry.path.startsWith('records/')) {
      for (const line of decoder.decode(plain).split('\n')) {
        if (!line.trim()) continue;
        const record = JSON.parse(line);
        if (record.record_type === 'media') await supabase.rpc('account_recovery_stage_media', { p_operation_id: operationId, p_portable_id: record.portable_id, p_sha256: record.data.original_sha256, p_byte_size: record.data.size, p_content_type: record.data.content_type ?? null, p_selected: true });
        else await supabase.rpc('account_recovery_stage_item', { p_operation_id: operationId, p_portable_id: record.portable_id, p_record_type: record.record_type, p_ownership_scope: record.ownership_scope, p_payload: record, p_selected: true });
      }
    }
  }
  return Response.json({ operation_id: operationId, staged: true });
});
