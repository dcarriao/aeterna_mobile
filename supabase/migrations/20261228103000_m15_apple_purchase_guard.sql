begin;

create or replace function public.apple_purchase_readiness()
returns table(enabled boolean,reason text,active_provider text)
language sql security definer set search_path=public,pg_temp as $$
select
  c.production_processing_enabled
    and exists(select 1 from public.billing_provider_products p where p.provider='apple' and p.environment='production' and p.active)
    and not exists(
      select 1 from public.billing_subscriptions s
      join public.billing_spaces sp on sp.id=s.space_id
      where sp.owner_pessoa_id=public.pessoa_autenticada_id()
        and s.status in ('active','grace')
        and coalesce(s.provider,'')<>'apple'
    ),
  case
    when exists(select 1 from public.billing_subscriptions s join public.billing_spaces sp on sp.id=s.space_id where sp.owner_pessoa_id=public.pessoa_autenticada_id() and s.status in ('active','grace') and coalesce(s.provider,'')<>'apple') then 'active_other_provider'
    when not c.production_processing_enabled then 'apple_processing_disabled'
    when not exists(select 1 from public.billing_provider_products p where p.provider='apple' and p.environment='production' and p.active) then 'apple_products_not_enabled'
    else 'ready'
  end,
  (select s.provider from public.billing_subscriptions s join public.billing_spaces sp on sp.id=s.space_id where sp.owner_pessoa_id=public.pessoa_autenticada_id() and s.status in ('active','grace') order by s.id desc limit 1)
from public.apple_storekit_control c where c.id=true;
$$;

grant execute on function public.apple_purchase_readiness() to authenticated;

commit;
