import { adminClient, getSubscription, processSnapshot } from '../_shared/google_play.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  try {
    const authorization = request.headers.get('Authorization');
    if (!authorization?.startsWith('Bearer ')) return Response.json({ error: 'authentication_required' }, { status: 401 });
    const admin = adminClient();
    const { data: user, error: authError } = await admin.auth.getUser(authorization.slice('Bearer '.length));
    if (authError || !user.user) return Response.json({ error: 'authentication_required' }, { status: 401 });
    const body = await request.json();
    const purchaseToken = String(body.purchase_token ?? '');
    if (!purchaseToken) return Response.json({ error: 'purchase_token_required' }, { status: 400 });
    const snapshot = await getSubscription(purchaseToken);
    const { data: person } = await admin.from('pessoas').select('id').eq('auth_user_id', user.user.id).single();
    const { data: link } = await admin.from('google_app_account_links').select('pessoa_id,obfuscated_account_id').eq('pessoa_id', person?.id ?? -1).single();
    if (!person || !link || snapshot.externalAccountIdentifiers?.obfuscatedExternalAccountId !== link.obfuscated_account_id) return Response.json({ error: 'google_account_binding_mismatch' }, { status: 403 });
    const result = await processSnapshot(admin, snapshot, `purchase:${purchaseToken}`, body.operation === 'restore' ? 'restore' : 'purchase');
    return Response.json(result);
  } catch (error) {
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
