# aEterna Transfer Record (.etr) v1

## Purpose

`.etr` is a portable archive for export, recovery and future import. It is independent of Supabase primary keys and does not carry operational permissions into another account.

The current implementation is a format foundation only. It does not export real accounts, import data, freeze accounts or delete production content.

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

## Future import rules

Import is not implemented in M.8. A future importer must preserve original portable IDs, create a new ID map, retain ownership provenance, resolve references only when authorized, reject unresolved permission assumptions, and never delete or overwrite existing content implicitly.
