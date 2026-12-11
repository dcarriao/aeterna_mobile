begin;
-- The preceding notification function is intentionally retained on rollback;
-- this migration only refines an existing trigger function.
commit;
