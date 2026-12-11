import { createHash } from 'node:crypto';
import { adminClient, eventType, ingestTransaction, verifyNotification, verifyRenewalInfo, verifyTransaction } from '../_shared/apple_storekit.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  const admin = adminClient();
  let notificationId: number | null = null;
  try {
    const body = await request.json();
    const signedPayload = String(body.signedPayload ?? '');
    if (!signedPayload) return Response.json({ error: 'signedPayload_required' }, { status: 400 });
    const verified = await verifyNotification(signedPayload);
    const payload = verified.payload;
    const data = payload.data;
    const signedTransaction = data?.signedTransactionInfo;
    if (data?.signedRenewalInfo) await verifyRenewalInfo(verified.environment, data.signedRenewalInfo);
    const transaction = signedTransaction ? await verifyTransaction(signedTransaction) : null;
    const notificationUuid = String(payload.notificationUUID);
    const hash = createHash('sha256').update(signedPayload).digest('hex');
    const { data: claim, error: claimError } = await admin.rpc('apple_claim_notification', {
      p_notification_uuid: notificationUuid,
      p_notification_type: String(payload.notificationType),
      p_subtype: payload.subtype ?? null,
      p_environment: verified.environment,
      p_bundle_id: String(data?.bundleId ?? ''),
      p_original_transaction_id: transaction?.originalTransactionId ?? null,
      p_transaction_id: transaction?.transactionId ?? null,
      p_payload_hash: hash,
      p_payload: { notificationType: payload.notificationType, subtype: payload.subtype, environment: verified.environment },
    });
    if (claimError) throw claimError;
    notificationId = claim?.[0]?.notification_id ?? null;
    if (claim?.[0]?.duplicate) return Response.json({ accepted: true, duplicate: true });
    if (!transaction || !notificationId) {
      if (notificationId) await admin.rpc('apple_finish_notification', { p_notification_id: notificationId, p_status: 'ignored', p_error_message: 'notification_without_transaction' });
      return Response.json({ accepted: true, ignored: true });
    }
    await ingestTransaction(admin, transaction, 'notification', String(payload.notificationType));
    await admin.rpc('apple_finish_notification', { p_notification_id: notificationId, p_status: 'processed' });
    return Response.json({ accepted: true, duplicate: false, notification_type: payload.notificationType, event_type: eventType(String(payload.notificationType), payload.subtype) });
  } catch (error) {
    if (notificationId) await admin.rpc('apple_finish_notification', { p_notification_id: notificationId, p_status: 'failed', p_error_message: String(error) });
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
