-- Império Shinobi — migração 044: buff de recursos 20% por nível
-- João 2026-12-28: cada nível do Hokage dá +20% nos 3 recursos
-- (Nv1 +20% … Nv5 +100% … Nv10 +200%). Especialidade não afeta.
-- Sem retroativo: crédito futuro usa res_last_ms já existente.
-- Idempotente. Backup antes de aplicar.
create or replace function private.support_res_bonus(p_level int)
returns numeric language sql immutable as $$
  select 0.20 * greatest(1, least(10, coalesce(p_level,1))) $$;
revoke all on function private.support_res_bonus(int)
  from public, anon, authenticated;
