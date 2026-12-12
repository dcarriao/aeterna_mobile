create unique index if not exists curador_sessoes_memorial_active_idx
  on public.curador_sessoes(memorial_id, usuario_id)
  where status='em_andamento' and memorial_id is not null;
