-- Sessões são recursos independentes. A sessão ativa exibida pela UI é a mais
-- recente, não uma restrição de unicidade que possa bloquear exclusões.
drop index if exists public.curador_sessoes_legacy_active_idx;
