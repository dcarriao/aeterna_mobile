begin;
alter table public.communities drop constraint if exists communities_check;
commit;
