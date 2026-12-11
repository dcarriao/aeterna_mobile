# M.16 — Google Play Billing contract

## Official references consulted

- https://developer.android.com/google/play/billing
- https://developer.android.com/google/play/billing/integrate
- https://developer.android.com/google/play/billing/security
- https://developer.android.com/google/play/billing/rtdn-reference
- https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptionsv2/get

## Source of truth

Google Play is the Android purchase surface. The backend remains the authority
for purchase verification, account binding, catalog mapping and effective M.14
entitlements. The client never grants access from a local `Purchase` object.

Google Billing Library `9.2.1` is used in Android. The app receives localized
ProductDetails, base plans and offer tokens from Google Play. The backend uses
the internal cent catalog and never trusts client prices or capacities.

## Catalog

Five subscription products are mapped with two base plans each:

- `aeterna_200mb`: `monthly`, `yearly`
- `aeterna_500mb`: `monthly`, `yearly`
- `aeterna_1gb`: `monthly`, `yearly`
- `aeterna_2gb`: `monthly`, `yearly`
- `aeterna_unlimited`: `monthly`, `yearly`

The ten mappings are inactive because no Google Play Console catalog access was
available. No external product was created. `offerId` and `offerToken` are
accepted by the Android bridge but partner programs are not implemented.

## Account and purchase flow

1. Authenticated Flutter requests a backend-generated `obfuscatedAccountId`.
2. Android passes it to `BillingFlowParams`.
3. Flutter sends the `purchaseToken` to `google-purchase`.
4. The edge function calls `purchases.subscriptionsv2.get` with package
   `br.com.aeternalegado.app`.
5. The backend validates product, base plan, expiry, state, test purchase and
   obfuscated account identity.
6. M.14 records and processes the normalized event.
7. Only after durable entitlement processing does the backend acknowledge the
   subscription.

`purchaseToken` is the unique Google identity. It cannot be bound to another
account. `linkedPurchaseToken` is recorded during plan replacement and the old
token is revoked for the same owner.

## RTDN

`google-rtdn` accepts Cloud Pub/Sub push messages only after validating the
Google OIDC bearer token, expected audience and optional publisher service
account. It validates the package name, claims message IDs idempotently, then
queries the Google Developer API. RTDN is treated as a state-change signal, not
as a complete receipt.

Subscription notifications map to pending, active/renewal, grace, account
hold, canceled, paused, expired and revoked states. The API response is always
the state used for M.14 processing.

## Test purchases and controls

Google's `testPurchase` response field is checked server-side. Test purchases
are recorded for audit but do not grant production benefits. Processing controls
are disabled in M.16:

- `google_play_control.production_processing_enabled=false`;
- `google_play_control.test_processing_enabled=false`;
- M.14 `billing_execution_control.real_provider_processing_enabled=false`.

There is no Apple-style sandbox assumption. Google test status comes from the
official Developer API response.

## External Google Play Console and Cloud actions

1. Verify whether the five product IDs already exist in Play Console; do not
   create duplicate identifiers.
2. Create only missing subscription products and their `monthly` and `yearly`
   base plans.
3. Set approved prices and regional availability in Play Console.
4. Grant the backend service account the minimum Google Play Developer API
   access required for `purchases.subscriptionsv2.get` and subscription
   acknowledgement.
5. Store the service-account JSON only as Edge Function secret
   `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON`.
6. Create a Cloud Pub/Sub topic and subscription for Google RTDN, configure
   the Play Console RTDN topic, and deliver push messages to
   `google-rtdn`.
7. Configure `GOOGLE_PUBSUB_AUDIENCE` and, when applicable,
   `GOOGLE_PUBSUB_SERVICE_ACCOUNT_EMAIL`.
8. Configure `M16_RECONCILIATION_SECRET` and deploy the three Google Edge
   Functions.
9. Add license testers and test accounts in Play Console.
10. Only after sandbox/test validation, activate mappings and processing flags
    in a separate controlled operation.

No external product, credential, Cloud topic, build or site was changed by
M.16.
