import { adminClient, apiClient, ingestTransaction, verifyTransaction, AppleEnvironment, GetTransactionHistoryVersion, Order, ProductType } from '../_shared/apple_storekit.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  if (request.headers.get('x-m15-reconciliation-secret') !== Deno.env.get('M15_RECONCILIATION_SECRET')) return Response.json({ error: 'unauthorized' }, { status: 401 });
  try {
    const body = await request.json();
    const originalTransactionId = String(body.original_transaction_id ?? '');
    const environment = body.environment === 'sandbox' ? 'sandbox' as AppleEnvironment : 'production' as AppleEnvironment;
    if (!originalTransactionId) return Response.json({ error: 'original_transaction_id_required' }, { status: 400 });
    const response = await apiClient(environment).getTransactionHistory(originalTransactionId, null, { sort: Order.ASCENDING, revoked: false, productTypes: [ProductType.AUTO_RENEWABLE] }, GetTransactionHistoryVersion.V2);
    const admin = adminClient();
    const results = [];
    for (const signedTransaction of response.signedTransactions ?? []) {
      const transaction = await verifyTransaction(signedTransaction);
      results.push(await ingestTransaction(admin, transaction, 'notification', 'DID_RENEW'));
    }
    return Response.json({ reconciled: results.length, has_more: response.hasMore ?? false, revision: response.revision ?? null });
  } catch (error) {
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
