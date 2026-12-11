begin;

drop function if exists public.billing_preservation_case_for_actor();
drop function if exists public.billing_preservation_content_catalog();
drop function if exists public.billing_preservation_selection_summary();
drop function if exists public.billing_set_preserved_memory_selection(bigint,boolean);
drop function if exists public.billing_delete_preservation_excess(bigint);
drop table if exists public.billing_preservation_deletion_runs;

commit;
