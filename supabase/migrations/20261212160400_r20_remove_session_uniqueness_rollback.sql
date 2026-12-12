create unique index if not exists curador_sessoes_legacy_active_idx
  on public.curador_sessoes(usuario_id)
  where status='em_andamento' and memorial_id is null;
