-- Império Shinobi — migração 050: cancelar feixe com animação de sumir
-- João 2026-12-29: ao cancelar, a cauda se desfaz da origem até o
-- destino (rápido e proporcional à distância = tempo de viagem do
-- feixe, 36 s/campo); domo e buff só encerram quando a cauda chega.
-- Antes o cancelamento apagava o feixe na hora. Idempotente.
-- Backup antes de aplicar, como sempre.

alter table private.hokage_supports
  add column if not exists cancel_start_ms bigint,
  add column if not exists cancel_end_ms bigint;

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

-- cancelar NÃO apaga na hora: marca o início do desfazimento e move
-- expires_ms para o fim da cauda. Como domo/buff/chakra/círculo já
-- derivam de status='active' + arrive_ms/expires_ms, tudo continua
-- valendo até a cauda chegar ao destino; aí support_tick encerra
-- como 'cancelled', devolve o círculo e liquida o chakra.
create or replace function public.hokage_support_cancel(p_id bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); s private.hokage_supports;
  now bigint := private.now_ms(); retract_ms bigint; end_ms bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select * into s from private.hokage_supports
   where id = p_id and owner = uid and status = 'active' for update;
  if not found then raise exception 'apoio não encontrado'; end if;
  if s.cancel_start_ms is not null then
    return jsonb_build_object('ok', true, 'cancelling', true,
      'support', private.support_json(s));
  end if;
  -- rápido e proporcional: mesmo tempo que o feixe levou p/ chegar
  -- (36 s/campo, mínimo 36 s). Se o domo já acabaria antes, mantém.
  retract_ms := greatest(36000, s.arrive_ms - s.depart_ms);
  end_ms := least(s.expires_ms, now + retract_ms);
  if end_ms <= now then end_ms := now + 1000; end if;
  update private.hokage_supports
     set cancel_start_ms = now, cancel_end_ms = end_ms,
         expires_ms = end_ms
   where id = p_id
   returning * into s;
  return jsonb_build_object('ok', true, 'cancelling', true,
    'support', private.support_json(s));
end $$;
revoke all on function public.hokage_support_cancel(bigint)
  from public, anon;
grant execute on function public.hokage_support_cancel(bigint)
  to authenticated;

-- support_tick (base 043): vencido com cancelamento encerra como
-- 'cancelled' (não 'ended'); quebrar por Hokage fora continua igual.
create or replace function private.support_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare s record;
begin
  perform private.support_resource_tick();
  for s in select hs.id from private.hokage_supports hs
            where hs.status = 'active'
              and not exists (select 1 from private.leaders l
                               where l.owner = hs.owner and l.alive
                                 and l.status in ('home','attuning')
                                 and coalesce(l.at_v, l.home_v) = hs.origin_v)
  loop
    perform private.support_finish(s.id, 'broken');
  end loop;
  for s in select id, cancel_start_ms from private.hokage_supports
            where status = 'active' and expires_ms <= private.now_ms() loop
    perform private.support_finish(s.id,
      case when s.cancel_start_ms is not null
           then 'cancelled' else 'ended' end);
  end loop;
end $$;
revoke all on function private.support_tick()
  from public, anon, authenticated;

select private.support_tick();
