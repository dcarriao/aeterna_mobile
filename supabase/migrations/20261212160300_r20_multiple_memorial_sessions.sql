-- Sessões de um mesmo participante no mesmo Memorial são independentes.
-- A unicidade legada para sessões sem Memorial permanece ativa.
drop index if exists public.curador_sessoes_memorial_active_idx;
