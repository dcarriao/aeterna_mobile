begin;
drop function if exists public.get_personalized_community_feed(integer,timestamptz);
drop function if exists public.set_community_feed_preferences(bigint[],bigint[]);
drop function if exists public.get_community_feed_preferences();
drop table if exists public.community_feed_preferences;
commit;
