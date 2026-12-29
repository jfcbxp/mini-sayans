-- Império Shinobi — migração 051: support_json completo (correção)
-- João 2026-12-29: ao mandar o feixe, a tabela mostrou
-- "undefined|undefined" e o mapa quebrou com createRadialGradient
-- non-finite — o support_json ao vivo divergiu e parou de mandar
-- origin_x/origin_y/target_x/target_y/nomes. Esta migração reafirma
-- o support_json explícito da 050 e verifica no fim. Idempotente.
-- Backup antes de aplicar, como sempre.

-- support_json (base 046) + cancel_start_ms/cancel_end_ms
create or replace function private.support_json(s private.hokage_supports)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'id', s.id, 'owner', s.owner,
    'owner_name', (select name from private.players where user_id = s.owner),
    'origin_v', s.origin_v,
    'origin_x', (select x from private.villages where id = s.origin_v),
    'origin_y', (select y from private.villages where id = s.origin_v),
    'origin_name', (select name from private.villages where id = s.origin_v),
    'target_kind', s.target_kind, 'target_v', s.target_v,
    'target_march', s.target_march, 'target_stationed', s.target_stationed,
    'target_x', case when s.target_kind = 'march' then
        (select tv.x from private.marches m
           join private.villages tv on tv.id = m.to_v
          where m.id = s.target_march)
      else (select x from private.villages where id = s.target_v) end,
    'target_y', case when s.target_kind = 'march' then
        (select tv.y from private.marches m
           join private.villages tv on tv.id = m.to_v
          where m.id = s.target_march)
      else (select y from private.villages where id = s.target_v) end,
    'target_name', case when s.target_kind = 'march' then 'tropa em marcha'
      else (select name from private.villages where id = s.target_v) end,
    'march_from_x', (select fv.x from private.marches m
       join private.villages fv on fv.id = m.from_v where m.id = s.target_march),
    'march_from_y', (select fv.y from private.marches m
       join private.villages fv on fv.id = m.from_v where m.id = s.target_march),
    'march_depart_ms', (select depart_ms from private.marches
       where id = s.target_march),
    'march_arrive_ms', (select arrive_ms from private.marches
       where id = s.target_march),
    'circle', s.circle, 'specialty', s.specialty, 'element', s.element,
    'level', s.level, 'power', s.power,
    'resource_bonus', case when s.target_kind = 'village'
        then private.support_res_bonus(s.level) else 0 end,
    'chakra_start_pct', s.chakra_start_pct,
    'depart_ms', s.depart_ms, 'arrive_ms', s.arrive_ms,
    'expires_ms', s.expires_ms, 'finished_ms', s.finished_ms,
    'cancel_start_ms', s.cancel_start_ms,
    'cancel_end_ms', s.cancel_end_ms,
    'status', s.status) $$;
revoke all on function private.support_json(private.hokage_supports)
  from public, anon, authenticated;


-- verificação: falha fechado se o support_json não expuser as coordenadas
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'private' and p.proname = 'support_json';
  if def is null or position('origin_x' in def) = 0
     or position('target_x' in def) = 0
     or position('origin_name' in def) = 0 then
    raise exception '051: support_json sem coordenadas — nada aplicado';
  end if;
end $$;

select private.support_tick();
