-- Império Shinobi — migração 046: HP e chakra do Hokage no Monumento
-- João 2026-12-28: chakra drena durante o domo (cheio = nível horas,
-- Nv5 = 5h), recupera no mesmo tempo (100% em nível horas), e pode
-- reusar a partir de 1% com duração proporcional ao chakra disponível
-- (1% no Nv5 = 3 min de domo; 50% = 2h30). Substitui a recarga fixa
-- de 2h do Círculo de Chakra. HP: barra no Monumento (ferido grave
-- recupera ao longo da janela de recuperação; morto = 0).
-- Idempotente. Backup antes de aplicar, como sempre.

alter table private.leaders
  add column if not exists chakra_pct numeric not null default 1,
  add column if not exists chakra_updated_ms bigint;
alter table private.hokage_supports
  add column if not exists chakra_start_pct numeric,
  add column if not exists finished_ms bigint;

-- apoios existentes: chakra inicial proporcional à duração do domo
update private.hokage_supports
   set chakra_start_pct = least(1, greatest(0,
         (expires_ms - arrive_ms)::numeric / (level * 3600000.0)))
 where chakra_start_pct is null;
update private.hokage_supports
   set finished_ms = least(expires_ms,
         coalesce(cooldown_until - 2 * 3600000, expires_ms))
 where finished_ms is null and status <> 'active';
-- recarga fixa de 2h aposentada: quem manda agora é o chakra
update private.hokage_supports set cooldown_until = null
 where cooldown_until is not null;

-- chakra atual (0..1): drena no domo, recupera fora dele, mesma taxa
-- de 100% por (nível horas). Derivado do apoio ativo/último apoio,
-- então cancelar/quebrar/expirar não perde nem ganha chakra.
create or replace function private.leader_chakra_pct(l private.leaders)
returns numeric language plpgsql stable as $$
declare s record; now bigint := private.now_ms();
  full_ms numeric := greatest(1, least(10, coalesce(l.level,1))) * 3600000.0;
  start_pct numeric; finish_ms bigint; remaining numeric;
begin
  if not coalesce(l.alive,false) then return 0; end if;
  select * into s from private.hokage_supports
   where owner = l.owner and status = 'active' and expires_ms > now
   order by id desc limit 1;
  if found then
    start_pct := coalesce(s.chakra_start_pct,
      least(1, greatest(0,(s.expires_ms - s.arrive_ms)::numeric
        / (greatest(1,least(10,s.level)) * 3600000.0))));
    return least(1, greatest(0, start_pct
      - greatest(0, now - s.arrive_ms)::numeric
        / (greatest(1,least(10,s.level)) * 3600000.0)));
  end if;
  select * into s from private.hokage_supports
   where owner = l.owner and status <> 'active'
     and chakra_start_pct is not null
   order by id desc limit 1;
  if found then
    finish_ms := coalesce(s.finished_ms,
      s.cooldown_until - 2 * 3600000, s.expires_ms);
    if finish_ms >= coalesce(l.chakra_updated_ms, 0) then
      remaining := least(1, greatest(0, s.chakra_start_pct
        - greatest(0, least(finish_ms, s.expires_ms) - s.arrive_ms)::numeric
          / (greatest(1,least(10,s.level)) * 3600000.0)));
      return least(1, remaining
        + greatest(0, now - finish_ms)::numeric / full_ms);
    end if;
  end if;
  return least(1, greatest(0, coalesce(l.chakra_pct,1)
    + greatest(0, now - coalesce(l.chakra_updated_ms, now))::numeric
      / full_ms));
end $$;
revoke all on function private.leader_chakra_pct(private.leaders)
  from public, anon, authenticated;

create or replace function private.leader_hp_max(l private.leaders)
returns int language sql immutable as $$
  select 100 + 20 * (greatest(1,least(10,coalesce(l.level,1))) - 1)
       + 10 * least(12, coalesce((l.attrs->>'forca')::int,0)) $$;
revoke all on function private.leader_hp_max(private.leaders)
  from public, anon, authenticated;

-- HP atual: morto 0; ferido grave sobe de 10% a 100% ao longo da
-- janela de recuperação (12h base); vivo e são = cheio.
create or replace function private.leader_hp(l private.leaders)
returns int language sql stable as $$
  select case
    when not coalesce(l.alive,false) then 0
    when l.status = 'wounded'
         and coalesce(l.wounded_until,0) > private.now_ms()
      then round(private.leader_hp_max(l) * least(1, greatest(0.10,
             1 - 0.90 * (l.wounded_until - private.now_ms())::numeric
                 / (12 * 3600000.0))))::int
    else private.leader_hp_max(l) end $$;
revoke all on function private.leader_hp(private.leaders)
  from public, anon, authenticated;

-- leader_json (base 033) + hp/hp_max/chakra
create or replace function private.leader_json(l private.leaders) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'ordinal', l.ordinal, 'title', private.leader_title(l.ordinal),
    'name', l.name, 'element', l.element, 'specialty', l.specialty,
    'attrs', l.attrs, 'relic', l.relic, 'level', l.level, 'xp', l.xp,
    'xp_next', null, 'level_max', 10,
    'next_level_on_return', l.level < 10,
    'points_budget', 3 * l.level,
    'points_used', coalesce((select sum(value::int)
                               from jsonb_each_text(l.attrs)), 0),
    'status', l.status, 'alive', l.alive,
    'home_v', l.home_v, 'at_v', l.at_v,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'wounded_until', l.wounded_until,
    'appearance', private.leader_appearance_norm(l.appearance), 'eye', l.eye,
    'hp', private.leader_hp(l), 'hp_max', private.leader_hp_max(l),
    'chakra_pct', round(private.leader_chakra_pct(l), 4),
    'chakra_pct_at_ms', private.now_ms(),
    'power_attack', private.leader_power(l, 'attack'),
    'power_defense', private.leader_power(l, 'defense'),
    'pending', l.pending, 'died_ms', l.died_ms, 'cause', l.cause,
    'created_ms', l.created_ms) $$;
revoke all on function private.leader_json(private.leaders)
  from public, anon, authenticated;

-- support_json (base 041) + chakra_start_pct/finished_ms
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
    'status', s.status) $$;
revoke all on function private.support_json(private.hokage_supports)
  from public, anon, authenticated;

-- encerrar: credita recursos, devolve círculo, liquida o chakra
-- restante (sem recarga fixa — recupera na taxa de 100%/nível horas)
create or replace function private.support_finish(p_id bigint, p_status text)
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record; v record; k text; n int; now bigint := private.now_ms();
  remaining numeric;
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
  remaining := least(1, greatest(0,
    coalesce(s.chakra_start_pct, 1)
    - greatest(0, least(now, s.expires_ms) - s.arrive_ms)::numeric
      / (greatest(1,least(10,s.level)) * 3600000.0)));
  update private.leaders
     set chakra_pct = remaining, chakra_updated_ms = now
   where owner = s.owner and alive;
  update private.hokage_supports
     set status = p_status, finished_ms = now, cooldown_until = null
   where id = p_id;
end $$;
revoke all on function private.support_finish(bigint,text)
  from public, anon, authenticated;

-- ativar: sem recarga fixa; exige chakra >= 1% e a duração do domo
-- é proporcional ao chakra disponível (cheio = nível horas)
do $$
declare def text; novo text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'hokage_support_start';
  if def is null then raise exception '046: hokage_support_start não existe'; end if;

  if position('chakra_pct_v' in def) = 0 then
    novo := regexp_replace(def, '(target_owner uuid;\s*sid bigint;)',
      '\1 chakra_pct_v numeric;');
    if novo = def then
      raise exception '046 ancora declaracao — nada aplicado'; end if;
    def := novo;
  end if;

  -- remove o bloqueio da recarga fixa de 2h
  novo := regexp_replace(def,
    'if exists \(select 1 from private\.hokage_supports\s+where owner = uid\s+and coalesce\(cooldown_until,0\) > now\) then\s+raise exception ''[^'']*'';\s+end if;', '');
  def := novo;

  if position('dur_ms := round(l.level * 3600 * 1000 * chakra_pct_v)' in def) = 0 then
    novo := regexp_replace(def,
      'dur_ms := l\.level \* 3600 \* 1000;',
      'chakra_pct_v := (select private.leader_chakra_pct(ll) from private.leaders ll where ll.owner = uid and ll.alive);'
      || ' if coalesce(chakra_pct_v,0) < 0.01 then raise exception ''Chakra do Hokage abaixo de 1%% — aguarde recuperar (1%% = % min de domo no nível %)'', round(l.level * 36.0 / 60.0, 1), l.level; end if;'
      || ' dur_ms := round(l.level * 3600 * 1000 * chakra_pct_v)::bigint;');
    if novo = def then
      raise exception '046 ancora dur_ms — nada aplicado'; end if;
    def := novo;
  end if;

  if position('chakra_start_pct' in def) = 0 then
    novo := regexp_replace(def,
      '(insert into private\.hokage_supports\(owner, origin_v, target_kind,\s+target_v, target_march, target_stationed, circle, specialty,\s+element, level, power, depart_ms, arrive_ms, expires_ms, created_ms\))',
      'insert into private.hokage_supports(owner, origin_v, target_kind, target_v, target_march, target_stationed, circle, specialty, element, level, power, depart_ms, arrive_ms, expires_ms, created_ms, chakra_start_pct)');
    if novo = def then
      raise exception '046 ancora insert colunas — nada aplicado'; end if;
    def := novo;
    novo := regexp_replace(def,
      '(power_v, now, now \+ travel_ms, now \+ travel_ms \+ dur_ms, now\))',
      'power_v, now, now + travel_ms, now + travel_ms + dur_ms, now, chakra_pct_v)');
    if novo = def then
      raise exception '046 ancora insert valores — nada aplicado'; end if;
    def := novo;
  end if;

  execute def;
end $$;

-- ataque na origem quebra o círculo: registra o fim (chakra liquida
-- pela derivação) e aposenta a recarga de 2h também nesse caminho
do $$
declare def text; novo text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '046: process_due_events não existe'; end if;
  if position('finished_ms = private.now_ms()' in def) = 0 then
    novo := regexp_replace(def,
      'update private\.hokage_supports set status = ''broken'',\s+cooldown_until = private\.now_ms\(\) \+ 2 \* 3600 \* 1000\s+where id = sup_def\.id;',
      'update private.hokage_supports set status = ''broken'', finished_ms = private.now_ms(), cooldown_until = null where id = sup_def.id;');
    if novo = def then
      raise notice '046: ancora quebra do circulo nao casou (compacto vivo?) — chakra deriva do cooldown antigo';
    else
      execute novo;
    end if;
  end if;
end $$;

select private.support_tick();
