-- Associação formal N:N entre memórias e Memoriais.
-- memorias.memorial_id permanece intacto como compatibilidade legada.

create table if not exists public.memoria_memoriais (
  memoria_id bigint not null references public.memorias(id) on delete cascade,
  memorial_id bigint not null references public.memoriais(id) on delete cascade,
  criado_em timestamptz not null default now(),
  primary key (memoria_id, memorial_id)
);

create index if not exists memoria_memoriais_memorial_idx
  on public.memoria_memoriais (memorial_id, memoria_id);

-- Preserva associações já representadas pela coluna legada sem reescrevê-la.
insert into public.memoria_memoriais (memoria_id, memorial_id)
select id, memorial_id::bigint
from public.memorias
where memorial_id is not null
on conflict do nothing;

create or replace function public.pessoa_pode_gerenciar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.memorias m
    where m.id = p_memoria_id
      and m.usuario_id = public.pessoa_autenticada_id()
  )
  or exists (
    select 1
    from public.memoriais m
    where m.id = p_memorial_id
      and m.usuario_id = public.pessoa_autenticada_id()
  );
$$;

revoke all on function public.pessoa_pode_gerenciar_memoria_memorial(bigint, bigint)
  from public;
grant execute on function public.pessoa_pode_gerenciar_memoria_memorial(bigint, bigint)
  to public;

create or replace function public.associar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id, p_memorial_id) then
    raise exception 'memoria_memorial_not_authorized'
      using errcode = '42501';
  end if;

  insert into public.memoria_memoriais (memoria_id, memorial_id)
  values (p_memoria_id, p_memorial_id)
  on conflict do nothing;
end;
$$;

create or replace function public.desassociar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id, p_memorial_id) then
    raise exception 'memoria_memorial_not_authorized'
      using errcode = '42501';
  end if;

  delete from public.memoria_memoriais
  where memoria_id = p_memoria_id
    and memorial_id = p_memorial_id;
end;
$$;

revoke all on function public.associar_memoria_memorial(bigint, bigint) from public;
revoke all on function public.desassociar_memoria_memorial(bigint, bigint) from public;
grant execute on function public.associar_memoria_memorial(bigint, bigint) to public;
grant execute on function public.desassociar_memoria_memorial(bigint, bigint) to public;

alter table public.memoria_memoriais enable row level security;

drop policy if exists memoria_memoriais_select_authorized
  on public.memoria_memoriais;
create policy memoria_memoriais_select_authorized
on public.memoria_memoriais
for select
using (
  public.pessoa_pode_gerenciar_memoria_memorial(memoria_id, memorial_id)
);

drop policy if exists memoria_memoriais_insert_authorized
  on public.memoria_memoriais;
create policy memoria_memoriais_insert_authorized
on public.memoria_memoriais
for insert
with check (
  public.pessoa_pode_gerenciar_memoria_memorial(memoria_id, memorial_id)
);

drop policy if exists memoria_memoriais_delete_authorized
  on public.memoria_memoriais;
create policy memoria_memoriais_delete_authorized
on public.memoria_memoriais
for delete
using (
  public.pessoa_pode_gerenciar_memoria_memorial(memoria_id, memorial_id)
);

grant select, insert, delete on public.memoria_memoriais to public;
