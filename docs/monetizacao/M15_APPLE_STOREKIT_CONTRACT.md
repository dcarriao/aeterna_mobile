# M.15 — Apple StoreKit 2 contract

## Implemented source of truth

The aEterna backend remains the authority for identity, catalog, transaction
validation and effective benefits. StoreKit 2 is the iOS purchase surface;
Apple-signed transactions and App Store Server Notifications V2 are validated
server-side before the M.14 event processor is called.

Official references used:

- https://developer.apple.com/documentation/storekit
- https://developer.apple.com/documentation/appstoreserverapi
- https://developer.apple.com/documentation/appstoreservernotifications
- https://github.com/apple/app-store-server-library-node

The server uses Apple's `@apple/app-store-server-library` 3.1.0
`SignedDataVerifier` and `AppStoreServerAPIClient`. The verifier validates the
Apple root certificate chain, bundle ID, App Apple ID for production, expected
environment and signed payload before normalization.

## Product catalog

All products belong to one App Store subscription group, `aeterna_subscriptions`,
with increasing levels by capacity:

- `aeterna_200mb_monthly`, `aeterna_200mb_yearly`
- `aeterna_500mb_monthly`, `aeterna_500mb_yearly`
- `aeterna_1gb_monthly`, `aeterna_1gb_yearly`
- `aeterna_2gb_monthly`, `aeterna_2gb_yearly`
- `aeterna_unlimited_monthly`, `aeterna_unlimited_yearly`

M.15 creates inactive mappings for both Apple environments. The workspace has
no App Store Connect catalog access, so the existence of external products was
not asserted. The owner must verify existing product IDs before creating any
missing products. Mappings remain inactive until the products are externally
verified.

The internal `billing_plan_prices` catalog remains the source for cents,
periodicity and capacity. StoreKit provides the localized display price to the
iOS interface; the backend never trusts that display value for entitlement
decisions.

## Identity and transaction flow

1. Authenticated Flutter calls `apple_get_app_account_token`.
2. The backend creates one UUID token per aEterna person.
3. Native StoreKit 2 passes that token through
   `Product.PurchaseOption.appAccountToken`.
4. Flutter sends the signed transaction to `apple-transaction`.
5. The edge function verifies the signed JWS, binds the token to the
   authenticated person, resolves the active internal product mapping, and
   records the normalized M.14 event.
6. The transaction is finished only after the backend has durably recorded it.

`transactionId` identifies one purchase/renewal transaction. `originalTransactionId`
identifies the subscription family and cannot move to another account.

## Notifications and reconciliation

`apple-notifications` accepts only authenticated App Store Server Notifications
V2 payloads. Notification UUIDs are idempotent in
`apple_notification_events`. It maps renewals, cancellation-at-period-end,
grace, expiration, refund and revoke to M.14 events.

`apple-reconcile` uses the official App Store Server API transaction history
endpoint and reuses the same JWS verifier and M.14 processor. It is protected
by `M15_RECONCILIATION_SECRET` and is not enabled as an automatic job in M.15.

## Flutter iOS

`StoreKit2Bridge.swift` uses StoreKit 2 directly and leaves Android untouched.
It loads localized products, starts purchases with `appAccountToken`, observes
`Transaction.updates`, restores purchases, finishes durable transactions, and
opens Apple's subscription management screen. The existing Meu plano screen
shows the Apple section only on iOS.

The purchase button stays disabled while the server-side readiness guard is
disabled, while products are inactive, or while another provider has an active
subscription.

## Required backend secrets

These belong only to the Supabase Edge Function environment:

- `APPLE_ISSUER_ID`
- `APPLE_IN_APP_PURCHASE_KEY_ID`
- `APPLE_IN_APP_PURCHASE_KEY_P8`
- `APPLE_ROOT_CA_CERTS_B64`
- `M15_RECONCILIATION_SECRET`

No secret is required by Flutter, Codemagic, the repository, or the client UI.

## External App Store Connect actions

1. Open App Store Connect for app Apple ID `6784800243` and bundle
   `br.com.aeternalegado.app`.
2. Verify whether the ten product IDs above already exist; do not create a
   duplicate identifier.
3. Create one auto-renewable subscription group named `aeterna_subscriptions`
   if it does not already exist.
4. Create only missing product IDs in the capacity order shown in this file.
5. Set the approved Brazilian prices in App Store Connect. Apple will provide
   localized storefront prices; do not copy localized values into the internal
   cent catalog.
6. Complete subscription metadata, review information, terms and privacy URLs.
7. In Users and Access > Integrations > In-App Purchase, create the server API
   key and record its issuer ID and key ID. Store the `.p8` only in Edge
   Function secrets.
8. Download the Apple Root Certificates from
   https://www.apple.com/certificateauthority/ and configure their base64
   values in `APPLE_ROOT_CA_CERTS_B64`.
9. Configure the production and sandbox App Store Server Notifications V2 URL
   to the deployed `apple-notifications` function.
10. After external review, enable mappings in `billing_provider_products`, then
   enable the Apple and M.14 production processing controls in a separate
   controlled operation. M.15 leaves both disabled.

These actions were not performed by this implementation and no Apple
credentials were requested or changed.
