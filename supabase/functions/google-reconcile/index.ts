import { adminClient, getSubscription, processSnapshot } from '../_shared/google_play.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  if (request.headers.get('x-m16-reconciliation-secret') !== Deno.env.get('M16_RECONCILIATION_SECRET')) return Response.json({ error: 'unauthorized' }, { status: 401 });
  try {
    const body = await request.json();
    const purchaseToken = String(body.purchase_token ?? '');
    if (!purchaseToken) return Response.json({ error: 'purchase_token_required' }, { status: 400 });
    const result = await processSnapshot(adminClient(), await getSubscription(purchaseToken), `reconcile:${purchaseToken}`, 'restore');
    return Response.json({ reconciled: true, result });
  } catch (error) {
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
