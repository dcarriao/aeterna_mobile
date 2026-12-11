import { createClient, SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { createRemoteJWKSet, importPKCS8, jwtVerify, SignJWT } from 'npm:jose@5.10.0';

export const packageName = 'br.com.aeternalegado.app';

type GoogleSubscriptionResponse = {
  subscriptionState?: string;
  latestOrderId?: string;
  linkedPurchaseToken?: string;
  testPurchase?: unknown;
  acknowledgementState?: string;
  externalAccountIdentifiers?: { obfuscatedExternalAccountId?: string };
  lineItems?: Array<{ productId?: string; expiryTime?: string; offerDetails?: { basePlanId?: string; offerId?: string } }>;
};

export type GoogleSnapshot = GoogleSubscriptionResponse & { packageName: string; purchaseToken: string };

export function adminClient(): SupabaseClient {
  return createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
}

async function accessToken(): Promise<string> {
  const raw = Deno.env.get('GOOGLE_PLAY_SERVICE_ACCOUNT_JSON');
  if (!raw) throw new Error('google_service_account_not_configured');
  const account = JSON.parse(raw);
  const now = Math.floor(Date.now() / 1000);
  const key = await importPKCS8(account.private_key.replace(/\\n/g, '\n'), 'RS256');
  const assertion = await new SignJWT({ scope: 'https://www.googleapis.com/auth/androidpublisher' })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(account.client_email)
    .setAudience(account.token_uri)
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(key);
  const response = await fetch(account.token_uri, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }) });
  if (!response.ok) throw new Error(`google_oauth_failed:${response.status}`);
  const body = await response.json();
  return body.access_token;
}

export async function getSubscription(purchaseToken: string): Promise<GoogleSnapshot> {
  const token = await accessToken();
  const url = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${encodeURIComponent(packageName)}/purchases/subscriptionsv2/tokens/${encodeURIComponent(purchaseToken)}`;
  const response = await fetch(url, { headers: { authorization: `Bearer ${token}`, accept: 'application/json' } });
  if (!response.ok) throw new Error(`google_subscription_lookup_failed:${response.status}`);
  return { ...(await response.json()), packageName, purchaseToken };
}

export async function acknowledge(productId: string, purchaseToken: string): Promise<void> {
  const token = await accessToken();
  const url = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${encodeURIComponent(packageName)}/purchases/subscriptions/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(purchaseToken)}:acknowledge`;
  const response = await fetch(url, { method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: '{}' });
  if (!response.ok && response.status !== 409) throw new Error(`google_acknowledge_failed:${response.status}`);
}

export async function verifyPubSubPush(request: Request): Promise<void> {
  const authorization = request.headers.get('authorization');
  const audience = Deno.env.get('GOOGLE_PUBSUB_AUDIENCE');
  if (!authorization?.startsWith('Bearer ') || !audience) throw new Error('google_pubsub_auth_required');
  const jwks = createRemoteJWKSet(new URL('https://www.googleapis.com/oauth2/v3/certs'));
  const { payload } = await jwtVerify(authorization.slice('Bearer '.length), jwks, { issuer: ['https://accounts.google.com', 'accounts.google.com'], audience });
  const expectedEmail = Deno.env.get('GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL');
  if (expectedEmail && payload.email !== expectedEmail) throw new Error('google_pubsub_identity_invalid');
}

function stateOf(snapshot: GoogleSnapshot): { state: string; eventType: string } {
  switch (snapshot.subscriptionState) {
    case 'SUBSCRIPTION_STATE_PENDING': return { state: 'pending', eventType: 'pending' };
    case 'SUBSCRIPTION_STATE_ACTIVE': return { state: 'active', eventType: 'renewal' };
    case 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD': return { state: 'grace', eventType: 'grace' };
    case 'SUBSCRIPTION_STATE_ON_HOLD': return { state: 'hold', eventType: 'expire' };
    case 'SUBSCRIPTION_STATE_PAUSED': return { state: 'paused', eventType: 'expire' };
    case 'SUBSCRIPTION_STATE_CANCELED': return { state: 'canceled', eventType: 'cancel' };
    case 'SUBSCRIPTION_STATE_EXPIRED': return { state: 'expired', eventType: 'expire' };
    default: return { state: 'invalid', eventType: 'expire' };
  }
}

export async function processSnapshot(admin: SupabaseClient, snapshot: GoogleSnapshot, sourceEventId: string, operation: 'purchase' | 'restore' | 'rtdn') {
  if (snapshot.packageName !== packageName) throw new Error('google_package_mismatch');
  const line = snapshot.lineItems?.[0];
  const productId = line?.productId;
  const basePlanId = line?.offerDetails?.basePlanId;
  if (!productId || !basePlanId) throw new Error('google_product_or_base_plan_missing');
  const obfuscated = snapshot.externalAccountIdentifiers?.obfuscatedExternalAccountId;
  if (!obfuscated) throw new Error('google_obfuscated_account_id_missing');
  const { data: link, error: linkError } = await admin.from('google_app_account_links').select('pessoa_id,obfuscated_account_id').eq('obfuscated_account_id', obfuscated).maybeSingle();
  if (linkError || !link) throw new Error('google_account_not_linked');
  const externalProductId = `${productId}:${basePlanId}`;
  const { data: mapping, error: mappingError } = await admin.from('billing_provider_products').select('plan_code,price_id,active').eq('provider', 'google').eq('environment', 'production').eq('external_product_id', externalProductId).maybeSingle();
  if (mappingError || !mapping || !mapping.active) throw new Error('google_product_not_enabled');
  const { data: price, error: priceError } = await admin.from('billing_plan_prices').select('amount_cents,currency').eq('id', mapping.price_id).single();
  if (priceError || !price) throw new Error('google_internal_price_not_found');
  const { data: space, error: spaceError } = await admin.from('billing_spaces').select('id').eq('owner_pessoa_id', link.pessoa_id).order('id', { ascending: true }).limit(1).single();
  if (spaceError || !space) throw new Error('google_billing_space_not_found');
  const { state, eventType } = stateOf(snapshot);
  const isTest = snapshot.testPurchase != null;
  const expiry = line?.expiryTime ?? null;
  const payload = { product_id: externalProductId, google_product_id: productId, google_base_plan_id: basePlanId, google_offer_id: line?.offerDetails?.offerId ?? null, obfuscated_account_id: obfuscated, test_purchase: isTest, period_end: expiry };
  const { error: transactionError } = await admin.from('google_play_transactions').upsert({ purchase_token: snapshot.purchaseToken, package_name: packageName, google_product_id: productId, google_base_plan_id: basePlanId, google_offer_id: line?.offerDetails?.offerId ?? null, pessoa_id: link.pessoa_id, space_id: space.id, linked_purchase_token: snapshot.linkedPurchaseToken ?? null, purchase_state: isTest ? 'test' : state, acknowledgement_state: snapshot.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' ? 'acknowledged' : 'pending', test_purchase: isTest, expiry_time: expiry, latest_order_id: snapshot.latestOrderId ?? null, raw_state: snapshot });
  if (transactionError) throw new Error(`google_transaction_record_failed:${transactionError.message}`);
  if (snapshot.linkedPurchaseToken) await admin.from('google_play_transactions').update({ purchase_state: 'revoked', updated_at: new Date().toISOString() }).eq('purchase_token', snapshot.linkedPurchaseToken).eq('pessoa_id', link.pessoa_id);
  if (isTest) return { accepted: true, testPurchase: true, durable: true, state };
  const { data: eventId, error: ingestError } = await admin.rpc('billing_ingest_provider_event', { p_provider: 'google', p_environment: 'production', p_provider_event_id: `google:${sourceEventId}`, p_event_type: operation === 'restore' ? 'restore' : operation === 'purchase' ? 'purchase' : eventType, p_provider_transaction_id: snapshot.purchaseToken, p_original_transaction_id: snapshot.purchaseToken, p_provider_subscription_id: snapshot.purchaseToken, p_pessoa_id: link.pessoa_id, p_space_id: space.id, p_plan_code: mapping.plan_code, p_price_id: mapping.price_id, p_amount_cents: price.amount_cents, p_currency: price.currency, p_payload: payload, p_verification_status: 'verified', p_simulated: false, p_event_sequence: Date.now(), p_occurred_at: new Date().toISOString() });
  if (ingestError) throw new Error(`google_billing_event_failed:${ingestError.message}`);
  const { data: processed, error: processError } = await admin.rpc('billing_process_provider_event', { p_event_id: eventId });
  if (processError) throw new Error(`google_billing_processing_failed:${processError.message}`);
  if (processed?.status === 'processed' && snapshot.acknowledgementState !== 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED') {
    await acknowledge(productId, snapshot.purchaseToken);
    await admin.from('google_play_transactions').update({ acknowledgement_state: 'acknowledged', updated_at: new Date().toISOString() }).eq('purchase_token', snapshot.purchaseToken);
  }
  return { accepted: true, testPurchase: false, durable: true, state, processed: processed?.status ?? 'unknown' };
}
