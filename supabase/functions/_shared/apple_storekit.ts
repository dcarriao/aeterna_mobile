import { createClient, SupabaseClient } from 'npm:@supabase/supabase-js@2';
import {
  AppStoreServerAPIClient,
  Environment,
  GetTransactionHistoryVersion,
  Order,
  ProductType,
  SignedDataVerifier,
} from 'npm:@apple/app-store-server-library@3.1.0';
import { Buffer } from 'node:buffer';

export type AppleEnvironment = 'sandbox' | 'production';

export type VerifiedAppleTransaction = {
  environment: AppleEnvironment;
  transactionId: string;
  originalTransactionId: string;
  productId: string;
  appAccountToken: string;
  bundleId: string;
  purchaseDate?: number;
  expiresDate?: number;
  revocationDate?: number;
  signedDate?: number;
  webOrderLineItemId?: string;
};

const bundleId = 'br.com.aeternalegado.app';
const appAppleId = 6784800243;

export function adminClient(): SupabaseClient {
  return createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );
}

function environmentValue(value: string): AppleEnvironment {
  if (value === 'Sandbox' || value === 'sandbox') return 'sandbox';
  if (value === 'Production' || value === 'production') return 'production';
  throw new Error('apple_environment_invalid');
}

function appleEnvironment(value: AppleEnvironment): Environment {
  return value === 'sandbox' ? Environment.SANDBOX : Environment.PRODUCTION;
}

function rootCertificates(): Buffer[] {
  const encoded = Deno.env.get('APPLE_ROOT_CA_CERTS_B64');
  if (!encoded) throw new Error('apple_root_certificates_not_configured');
  return encoded.split(',').filter(Boolean).map((item) => Buffer.from(item.trim(), 'base64'));
}

function verifier(environment: AppleEnvironment): SignedDataVerifier {
  return new SignedDataVerifier(
    rootCertificates(),
    true,
    appleEnvironment(environment),
    bundleId,
    environment === 'production' ? appAppleId : undefined,
  );
}

export async function verifyTransaction(jws: string): Promise<VerifiedAppleTransaction> {
  let lastError: unknown;
  for (const environment of ['production', 'sandbox'] as AppleEnvironment[]) {
    try {
      const payload = await verifier(environment).verifyAndDecodeTransaction(jws);
      const actualEnvironment = environmentValue(String(payload.environment));
      if (actualEnvironment !== environment || payload.bundleId !== bundleId) {
        throw new Error('apple_bundle_or_environment_mismatch');
      }
      if (!payload.appAccountToken) throw new Error('apple_app_account_token_missing');
      if (!payload.transactionId || !payload.originalTransactionId || !payload.productId) {
        throw new Error('apple_transaction_identity_missing');
      }
      return {
        environment,
        transactionId: String(payload.transactionId),
        originalTransactionId: String(payload.originalTransactionId),
        productId: String(payload.productId),
        appAccountToken: String(payload.appAccountToken),
        bundleId: String(payload.bundleId),
        purchaseDate: payload.purchaseDate,
        expiresDate: payload.expiresDate,
        revocationDate: payload.revocationDate,
        signedDate: payload.signedDate,
        webOrderLineItemId: payload.webOrderLineItemId,
      };
    } catch (error) {
      lastError = error;
    }
  }
  throw new Error(`apple_transaction_verification_failed:${String(lastError)}`);
}

export async function verifyNotification(signedPayload: string) {
  let lastError: unknown;
  for (const environment of ['production', 'sandbox'] as AppleEnvironment[]) {
    try {
      const payload = await verifier(environment).verifyAndDecodeNotification(signedPayload);
      const actualEnvironment = environmentValue(String(payload.data?.environment));
      if (actualEnvironment !== environment || payload.data?.bundleId !== bundleId) {
        throw new Error('apple_notification_bundle_or_environment_mismatch');
      }
      return { environment, payload };
    } catch (error) {
      lastError = error;
    }
  }
  throw new Error(`apple_notification_verification_failed:${String(lastError)}`);
}

export async function verifyRenewalInfo(environment: AppleEnvironment, jws: string) {
  return verifier(environment).verifyAndDecodeRenewalInfo(jws);
}

export function eventType(notificationType: string, subtype?: string): string {
  switch (notificationType) {
    case 'SUBSCRIBED':
    case 'OFFER_REDEEMED':
      return 'purchase';
    case 'DID_RENEW':
      return 'renewal';
    case 'DID_CHANGE_RENEWAL_STATUS':
      return subtype === 'AUTO_RENEW_DISABLED' ? 'cancel' : 'renewal';
    case 'DID_FAIL_TO_RENEW':
      return 'grace';
    case 'GRACE_PERIOD_EXPIRED':
    case 'EXPIRED':
      return 'expire';
    case 'REFUND':
    case 'REVOKE':
      return 'refund';
    default:
      return 'pending';
  }
}

export async function ingestTransaction(
  admin: SupabaseClient,
  transaction: VerifiedAppleTransaction,
  operation: 'purchase' | 'restore' | 'notification',
  notificationType?: string,
) {
  const { data: link, error: linkError } = await admin
    .from('apple_app_account_links')
    .select('pessoa_id,app_account_token')
    .eq('app_account_token', transaction.appAccountToken)
    .maybeSingle();
  if (linkError || !link) throw new Error('apple_app_account_token_not_linked');

  const { data: mapping, error: mappingError } = await admin
    .from('billing_provider_products')
    .select('plan_code,price_id,active')
    .eq('provider', 'apple')
    .eq('environment', transaction.environment)
    .eq('external_product_id', transaction.productId)
    .maybeSingle();
  if (mappingError || !mapping || !mapping.active) throw new Error('apple_product_not_enabled');

  const { data: price, error: priceError } = await admin
    .from('billing_plan_prices')
    .select('amount_cents,currency')
    .eq('id', mapping.price_id)
    .single();
  if (priceError || !price) throw new Error('apple_internal_price_not_found');

  const { data: space, error: spaceError } = await admin
    .from('billing_spaces')
    .select('id')
    .eq('owner_pessoa_id', link.pessoa_id)
    .order('id', { ascending: true })
    .limit(1)
    .single();
  if (spaceError || !space) throw new Error('apple_billing_space_not_found');

  const eventTypeValue = operation === 'restore'
    ? 'restore'
    : notificationType
      ? eventType(notificationType)
      : 'purchase';
  const occurredAt = new Date(transaction.signedDate ?? transaction.purchaseDate ?? Date.now());
  const periodStart = new Date(transaction.purchaseDate ?? Date.now()).toISOString();
  const periodEnd = transaction.expiresDate ? new Date(transaction.expiresDate).toISOString() : null;
  const payload = {
    product_id: transaction.productId,
    period_start: periodStart,
    ...(periodEnd ? { period_end: periodEnd } : {}),
    app_account_token: transaction.appAccountToken,
    web_order_line_item_id: transaction.webOrderLineItemId,
    source: operation,
  };
  const { data: eventId, error: ingestError } = await admin.rpc('billing_ingest_provider_event', {
    p_provider: 'apple',
    p_environment: transaction.environment,
    p_provider_event_id: `apple:${transaction.transactionId}:${notificationType ?? operation}`,
    p_event_type: eventTypeValue,
    p_provider_transaction_id: transaction.transactionId,
    p_original_transaction_id: transaction.originalTransactionId,
    p_provider_subscription_id: transaction.originalTransactionId,
    p_pessoa_id: link.pessoa_id,
    p_space_id: space.id,
    p_plan_code: mapping.plan_code,
    p_price_id: mapping.price_id,
    p_amount_cents: price.amount_cents,
    p_currency: price.currency,
    p_payload: payload,
    p_verification_status: 'verified',
    p_simulated: false,
    p_event_sequence: transaction.signedDate ?? transaction.purchaseDate ?? Date.now(),
    p_occurred_at: occurredAt.toISOString(),
  });
  if (ingestError) throw new Error(`apple_billing_event_failed:${ingestError.message}`);
  const { data: processed, error: processError } = await admin.rpc('billing_process_provider_event', { p_event_id: eventId });
  if (processError) throw new Error(`apple_billing_processing_failed:${processError.message}`);
  return { eventId, processed, pessoaId: link.pessoa_id };
}

export function apiClient(environment: AppleEnvironment): AppStoreServerAPIClient {
  const key = Deno.env.get('APPLE_IN_APP_PURCHASE_KEY_P8');
  const keyId = Deno.env.get('APPLE_IN_APP_PURCHASE_KEY_ID');
  const issuerId = Deno.env.get('APPLE_ISSUER_ID');
  if (!key || !keyId || !issuerId) throw new Error('apple_api_credentials_not_configured');
  return new AppStoreServerAPIClient(
    Buffer.from(key),
    keyId,
    issuerId,
    bundleId,
    appleEnvironment(environment),
  );
}

export { GetTransactionHistoryVersion, Order, ProductType };
