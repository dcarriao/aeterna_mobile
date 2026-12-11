import { adminClient, getSubscription, processSnapshot, verifyPubSubPush } from '../_shared/google_play.ts';

Deno.serve(async (request) => {
  if (request.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  let eventId: number | null = null;
  try {
    await verifyPubSubPush(request);
    const body = await request.json();
    const message = body.message;
    const data = JSON.parse(atob(String(message?.data ?? '')));
    if (data.packageName !== 'br.com.aeternalegado.app') throw new Error('google_package_mismatch');
    const notification = data.subscriptionNotification ?? data.oneTimeProductNotification ?? data.voidedPurchaseNotification;
    const purchaseToken = notification?.purchaseToken;
    const type = data.subscriptionNotification ? `SUBSCRIPTION_${notification.notificationType}` : data.oneTimeProductNotification ? `ONE_TIME_${notification.notificationType}` : 'VOIDED_PURCHASE';
    const admin = adminClient();
    const { data: claim, error: claimError } = await admin.rpc('google_claim_rtdn', { p_message_id: String(message.messageId), p_package_name: data.packageName, p_event_type: type, p_purchase_token: purchaseToken ?? null, p_event_time: data.eventTimeMillis ? new Date(Number(data.eventTimeMillis)).toISOString() : null, p_payload: data });
    if (claimError) throw claimError;
    eventId = claim?.[0]?.event_id ?? null;
    if (claim?.[0]?.duplicate) return Response.json({ accepted: true, duplicate: true });
    if (!purchaseToken || !data.subscriptionNotification) {
      if (eventId) await admin.rpc('google_finish_rtdn', { p_event_id: eventId, p_status: 'ignored', p_error_message: 'notification_without_subscription_token' });
      return Response.json({ accepted: true, ignored: true });
    }
    const result = await processSnapshot(admin, await getSubscription(purchaseToken), `rtdn:${message.messageId}`, 'rtdn');
    if (eventId) await admin.rpc('google_finish_rtdn', { p_event_id: eventId, p_status: 'processed' });
    return Response.json({ accepted: true, result });
  } catch (error) {
    if (eventId) await adminClient().rpc('google_finish_rtdn', { p_event_id: eventId, p_status: 'failed', p_error_message: String(error) });
    return Response.json({ error: String(error instanceof Error ? error.message : error) }, { status: 422 });
  }
});
