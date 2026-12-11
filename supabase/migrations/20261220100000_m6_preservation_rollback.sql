begin;

drop trigger if exists billing_preservation_space_change on public.billing_spaces;
drop trigger if exists billing_preservation_entitlement_change on public.billing_entitlements;
drop policy if exists billing_preservation_events_member_select on public.billing_preservation_events;

drop function if exists public.billing_memory_access_allowed(bigint,bigint);
drop function if exists public.billing_current_preservation();
drop function if exists public.billing_process_preservation_cases();
drop function if exists public.billing_evaluate_preservation(bigint,text);
drop function if exists public.billing_effective_capacity(bigint);
drop function if exists public.billing_record_preservation_event(bigint,bigint,bigint,text,text,text,jsonb);
drop function if exists public.billing_preservation_on_space_change();
drop function if exists public.billing_preservation_on_entitlement_change();

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and public.minor_content_access_allowed('memory',m.id) and (public.minor_content_access_allowed('memory',m.id) or m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;

drop table if exists public.billing_preservation_selections;
drop table if exists public.billing_preservation_events;

commit;
