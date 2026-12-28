-- Império Shinobi — migração 041: buff de recursos do apoio à distância
-- João 2026-12-28: domo em aldeia (aliada/própria) também aumenta a
-- produção dos 3 recursos, baseado só no nível do Hokage — a
-- especialidade NÃO afeta esse buff. +2% por nível (Nv1 +2% … Nv10 +20%),
-- só enquanto o domo estiver fechado (depois que o feixe chega).
-- Idempotente. Backup antes de aplicar, como sempre.

alter table private.hokage_supports
  add column if not exists res_last_ms bigint;
-- apoios já ativos: sem retroativo, começa a contar da aplicação
update private.hokage_supports
   set res_last_ms = least(expires_ms, greatest(arrive_ms, private.now_ms()))
 where res_last_ms is null;

create or replace function private.support_res_bonus(p_level int)
returns numeric language sql immutable as $$
  select 0.02 * greatest(1, least(10, coalesce(p_level,1))) $$;
revoke all on function private.support_res_bonus(int)
  from public, anon, authenticated;

-- novos apoios começam a contar quando o feixe chega
create or replace function private.support_res_init()
returns trigger language plpgsql as $$
begin
  if new.res_last_ms is null then new.res_last_ms := new.arrive_ms; end if;
  return new;
end $$;
drop trigger if exists hokage_supports_res_init on private.hokage_supports;
create trigger hokage_supports_res_init
  before insert on private.hokage_supports
  for each row execute function private.support_res_init();

-- credita o buff acumulado desde o último crédito (cap do Armazém)
create or replace function private.support_grant_resources(p_id bigint)
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record; v record; t0 bigint; t1 bigint; dt_h numeric;
  bonus numeric; speed numeric; res numeric[]; keys text[] := array['wood','clay','iron'];
  i int;
begin
  select * into s from private.hokage_supports where id = p_id;
  if not found or s.target_kind <> 'village' or s.target_v is null then
    return; end if;
  select * into v from private.villages where id = s.target_v for update;
  if not found or v.owner is null then return; end if;
  select * into s from private.hokage_supports
   where id = p_id and status = 'active' for update;
  if not found then return; end if;
  t0 := greatest(s.arrive_ms, coalesce(s.res_last_ms, s.arrive_ms));
  t1 := least(private.now_ms(), s.expires_ms);
  if t1 <= t0 then return; end if;
  dt_h := (t1 - t0) / 3600000.0;
  bonus := private.support_res_bonus(s.level);
  speed := coalesce((select world_speed from private.game_config where id = 1), 1);
  v.data := private.tick_data(v.data);
  res := array[(v.data->'res'->>0)::numeric,
               (v.data->'res'->>1)::numeric,
               (v.data->'res'->>2)::numeric];
  for i in 1..3 loop
    res[i] := least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
      res[i] + private.prod(coalesce((v.data->'b'->>keys[i])::int,0))
        * private.bonus_factor(v.data, i) * speed * bonus * dt_h);
  end loop;
  update private.villages
     set data = jsonb_set(v.data, '{res}', to_jsonb(res)) where id = v.id;
  update private.hokage_supports set res_last_ms = t1 where id = p_id;
end $$;
revoke all on function private.support_grant_resources(bigint)
  from public, anon, authenticated;

create or replace function private.support_resource_tick()
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record;
begin
  for s in select id from private.hokage_supports
            where status = 'active' and target_kind = 'village'
              and arrive_ms <= private.now_ms() loop
    perform private.support_grant_resources(s.id);
  end loop;
end $$;
revoke all on function private.support_resource_tick()
  from public, anon, authenticated;

-- encerrar credita o buff até agora antes de devolver o círculo
create or replace function private.support_finish(p_id bigint, p_status text)
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record; v record; k text; n int;
begin
  perform private.support_grant_resources(p_id);
  select * into s from private.hokage_supports
   where id = p_id and status = 'active' for update;
  if not found then return; end if;
  select * into v from private.villages where id = s.origin_v for update;
  if found then
    v.data := private.tick_data(v.data);
    for k, n in select key, value::int
                  from jsonb_each_text(s.circle) where value::int > 0 loop
      v.data := jsonb_set(v.data, array['troops', k],
        to_jsonb(coalesce((v.data->'troops'->>k)::int,0) + n));
    end loop;
    update private.villages set data = v.data where id = v.id;
  end if;
  update private.hokage_supports
     set status = p_status,
         cooldown_until = private.now_ms() + 2 * 3600 * 1000
   where id = p_id;
end $$;
revoke all on function private.support_finish(bigint,text)
  from public, anon, authenticated;

create or replace function private.support_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare s record;
begin
  perform private.support_resource_tick();
  for s in select id from private.hokage_supports
            where status = 'active' and expires_ms <= private.now_ms() loop
    perform private.support_finish(s.id, 'ended');
  end loop;
end $$;
revoke all on function private.support_tick()
  from public, anon, authenticated;

-- support_json ganha resource_bonus (0 fora de aldeia)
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
    'depart_ms', s.depart_ms, 'arrive_ms', s.arrive_ms,
    'expires_ms', s.expires_ms, 'status', s.status) $$;
revoke all on function private.support_json(private.hokage_supports)
  from public, anon, authenticated;

-- crédito periódico mesmo sem ninguém online (cron processa a cada 30s)
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '041: process_due_events não existe'; end if;
  if position('support_resource_tick' in def) = 0 then
    def := regexp_replace(def, '\mbegin\M',
      'begin perform private.support_resource_tick();');
    if position('support_resource_tick' in def) = 0 then
      raise exception '041 anchor process_due_events — nada aplicado'; end if;
    execute def;
  end if;
end $$;
