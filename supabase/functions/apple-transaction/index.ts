import { adminClient, ingestTransaction, verifyTransaction } from '../_shared/apple_storekit.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  try {
    const authorization = request.headers.get('Authorization');
    if (!authorization?.startsWith('Bearer ')) return Response.json({ error: 'authentication_required' }, { status: 401 });
    const admin = adminClient();
    const jwt = authorization.slice('Bearer '.length);
    const { data: authData, error: authError } = await admin.auth.getUser(jwt);
    if (authError || !authData.user) return Response.json({ error: 'authentication_required' }, { status: 401 });
    const body = await request.json();
    const signedTransaction = String(body.signed_transaction ?? '');
    const operation = body.operation === 'restore' ? 'restore' : 'purchase';
    if (!signedTransaction) return Response.json({ error: 'signed_transaction_required' }, { status: 400 });
    const transaction = await verifyTransaction(signedTransaction);
    const { data: person } = await admin.from('pessoas').select('id').eq('auth_user_id', authData.user.id).single();
    const { data: link } = await admin.from('apple_app_account_links').select('pessoa_id').eq('app_account_token', transaction.appAccountToken).single();
    if (!person || !link || person.id !== link.pessoa_id) return Response.json({ error: 'apple_account_binding_mismatch' }, { status: 403 });
    const result = await ingestTransaction(admin, transaction, operation);
    return Response.json({ accepted: true, durable_event_id: result.eventId, processing: result.processed?.status ?? 'unknown' });
  } catch (error) {
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
