# aEterna Transfer Record (.etr) v1

## Purpose

`.etr` is a portable archive for export, recovery and future import. It is independent of Supabase primary keys and does not carry operational permissions into another account.

M.9 adds authorized export of the account owner's content. It does not import data, freeze accounts or delete production content.

## Container

- ZIP64 container with UTF-8 entry names.
- Deflate compression for entries; ZIP data descriptors are used for streaming writes.
- `etr/manifest.json` is mandatory and is not included in its own `entries` list.
- All other entries must be declared by the manifest.
- Entry paths use `/`, are relative, and cannot contain `..`, `.`, `\\`, `:` or an absolute prefix.
- A reader enforces entry count, entry size, total size and compression-ratio limits before materializing data.
- Symlink entries are rejected.

## Manifest

The manifest has `magic: aeterna-etr`, `format_version: 1.0`, a portable `archive_id`, UTC creation time, producer, encryption descriptor and data-entry descriptors. Every data entry has a SHA-256 digest and uncompressed byte size.

The archive is portable because records use UUID-like `portable_id` values and references use those values, never Supabase primary keys. Importers must create a new mapping and must not assume permissions, memberships or ownership transfer.

## Entries

Recommended v1 entries:

- `records/memories.ndjson`
- `records/media.ndjson`
- `records/people.ndjson`
- `records/relationships.ndjson`
- `records/memorials.ndjson`
- `records/contributions.ndjson`
- `records/narratives.ndjson`
- `records/timeline.ndjson`
- `records/external_references.ndjson`
- `media/<sha256>.bin`

NDJSON is UTF-8 and supports streaming records. A physical media object appears once by SHA-256; records reference it by `object_ref`.

## Ownership and privacy

Each record declares `ownership_scope` as `owned`, `shared_reference`, `person_reference`, `community_reference` or `protected_minor`. Shared references and community references are descriptive provenance only. They do not grant access after import. Personal data and minor-related records require explicit export authorization; credentials, refresh tokens, password hashes, salts, device tokens, signing keys and secrets are never valid record fields.

## Encryption

The standard profile is AES-256-GCM with a random 96-bit nonce and authenticated tag, implemented with Pointy Castle. Key recovery is external to the archive and must use a standard password-based or key-wrapping protocol selected by the product security review. No proprietary algorithm or hidden recovery key is defined. The current Dart helper validates authenticated decryption for bounded payloads; chunked encrypted media is reserved for a future streaming implementation.

## Validation and corruption handling

Readers validate ZIP structure, path safety, ZIP64 sizes, compression ratio, UTF-8 names, manifest version, declared entries, SHA-256 digests and CRC32. Any mismatch rejects the archive. JSON schemas reject unknown unsafe structures at the contract layer. Importers must validate internal references before writing anything and must use a staging transaction.

## M.9 export RPC contract

The authenticated site consumer may use `etr_estimate_export(p_operation_id)` after `etr_start_export`. The operation must belong to the authenticated person and remain in `running` status. The RPC returns one row with `item_count bigint` and `byte_estimate bigint`, counts the authorized record types and media for that operation, and updates the corresponding audit row. It does not create, delete, or modify content. It is executable by `authenticated` and `service_role`; `anon` has no permission. The site must not trust client-supplied ownership, mode, case membership, or estimated values.

The export sequence is: `etr_start_export(p_mode, p_case_id)` -> `etr_estimate_export(p_operation_id)` -> `etr_export_records(...)` and `etr_export_media(...)` -> `etr_finish_export(...)`. The estimate is advisory and can differ from the final archive byte size after encryption and ZIP compression; the final size is recorded by `etr_finish_export`.

## Future import rules

Import is reserved for M.10. A future importer must preserve original portable IDs, create a new ID map, retain ownership provenance, resolve references only when authorized, reject unresolved permission assumptions, and never delete or overwrite existing content implicitly.
