import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

serve(async (request) => {
  if (request.method !== 'POST' || request.headers.get('x-m13-worker-secret') !== Deno.env.get('M13_WORKER_SECRET')) return new Response('Unauthorized', { status: 401 });
  const { request_id: requestId } = await request.json();
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { data: deletion, error } = await admin.from('account_deletion_requests').select('*').eq('id', requestId).eq('status', 'confirmed').single();
  if (error || !deletion) return Response.json({ error: 'deletion_request_not_found' }, { status: 404 });
  const started = await admin.rpc('account_deletion_begin_processing', { p_request_id: requestId });
  if (started.error) return Response.json({ error: started.error.message }, { status: 409 });

  // The destructive path is intentionally guarded by the database control row.
  // Before enabling it, this worker must run the audited ownership/community/legal-retention plan.
  return Response.json({ request_id: requestId, status: 'processing', destructive_execution: false, next: 'M13 physical execution remains disabled pending M.18' }, { status: 202 });
});
