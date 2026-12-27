-- Império Shinobi — migration 005: alinhamento cliente x backend real
-- Causa do incidente (2026-12-26): o banco real expõe bootstrap/game_state/
-- village_action/world_map/rpc_admin, mas o cliente publicado chama
-- register_with_invite/create_invite/get_state/build/train/map_around, que
-- não existiam. Qualquer erro no get_state faz o cliente cair na tela
-- "Fundar minha aldeia" (enterWorld trata erro como fora do mundo).
-- O erro invalid int "buildQ" indica cast de CHAVE de jsonb para inteiro
-- em alguma função real da família game_state/world_map (iterando o data
-- inteiro em vez de data->'b'); aqui pontos/níveis só somam as 8 chaves de
-- edifício com valor inteiro, então buildQ/trainQ nunca são castados.
-- Não altera tabelas nem dados: aldeia existente é preservada.
-- march() real já existe e não é tocado.

create or replace function public.register_with_invite(p_name text, p_invite text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cnt int; inv record; sx int; sy int; vid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if exists (select 1 from private.players where user_id = uid) then
    raise exception 'conta já entrou no mundo'; end if;
  select count(*) into cnt from private.players;
  if cnt = 0 then
    if (select owner_invite_hash from private.game_config where id = 1) is null
       or private.hash_code(coalesce(p_invite,'')) <>
          (select owner_invite_hash from private.game_config where id = 1)
    then raise exception 'código do dono inválido'; end if;
    sx := 500; sy := 500;
  else
    select * into inv from private.invites
     where code_hash = private.hash_code(coalesce(p_invite,''))
       and used_by is null and expires_at > now() for update;
    if not found then raise exception 'convite inválido ou expirado — mundo fechado'; end if;
    sx := inv.x; sy := inv.y;
  end if;
  insert into private.players(user_id, name) values (uid, trim(p_name));
  insert into private.villages(owner, name, x, y, data)
    values (uid, 'Aldeia de ' || trim(p_name), sx, sy, private.fresh_village())
    returning id into vid;
  if cnt > 0 then update private.invites set used_by = uid where code_hash = inv.code_hash; end if;
  insert into private.audit_log(account, at_ms, action, detail)
    values (uid, private.now_ms(), 'register', jsonb_build_object('x',sx,'y',sy));
  return jsonb_build_object('village', vid, 'spawn', jsonb_build_object('x',sx,'y',sy));
end $$;

create or replace function public.create_invite() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; f record; code text;
begin
  select * into v from private.villages where owner = uid order by id limit 1;
  if not found then raise exception 'sem aldeia'; end if;
  select * into f from private.free_field_near(v.x, v.y);
  if not found then raise exception 'sem campo livre perto'; end if;
  code := substr(md5(random()::text || private.now_ms()::text || uid::text), 1, 12);
  insert into private.invites(code_hash, from_user, x, y, expires_at)
    values (private.hash_code(code), uid, f.x, f.y, now() + interval '48 hours');
  return jsonb_build_object('code', code, 'spawn', jsonb_build_object('x',f.x,'y',f.y),
    'expires_at', now() + interval '48 hours');
end $$;

create or replace function public.get_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for v in select * from private.villages where owner = uid for update loop
    update private.villages set data = private.tick_data(v.data) where id = v.id;
  end loop;
  return jsonb_build_object(
    'serverTime', private.now_ms(),
    'world', jsonb_build_object('min',450,'max',549,'cx',500,'cy',500,
      'speed',(select world_speed from private.game_config where id=1),
      'timezone',(select timezone from private.game_config where id=1)),
    'villages', coalesce((select jsonb_agg(to_jsonb(vv) order by vv.id)
      from private.villages vv where vv.owner = uid), '[]'::jsonb),
    'marches', coalesce((select jsonb_agg(jsonb_build_object(
        'id',mm.id,'from_v',mm.from_v,'to_v',mm.to_v,'kind',mm.kind,
        'troops',mm.troops,'loot',mm.loot,'depart_ms',mm.depart_ms,
        'arrive_ms',mm.arrive_ms,'done',mm.done,
        'from_x',fv.x,'from_y',fv.y,'to_x',tv.x,'to_y',tv.y,
        'from_name',fv.name,'to_name',tv.name) order by mm.arrive_ms)
      from private.marches mm
      join private.villages fv on fv.id = mm.from_v
      join private.villages tv on tv.id = mm.to_v
      where mm.owner = uid and not mm.done), '[]'::jsonb),
    'reports', coalesce((select jsonb_agg(to_jsonb(rr) order by rr.at_ms desc)
      from (select * from private.reports where account = uid order by at_ms desc limit 30) rr), '[]'::jsonb),
    'players', coalesce((select jsonb_agg(jsonb_build_object(
        'name',p.name,'x',vv.x,'y',vv.y,'village',vv.name))
      from private.villages vv join private.players p on p.user_id = vv.owner), '[]'::jsonb),
    'build', private.buildings(), 'units', private.units());
end $$;

create or replace function public.build(p_village bigint, p_building text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; cfg jsonb := private.buildings()->p_building;
  lvl int; cost numeric[]; dur numeric; start_ms bigint; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found or cfg is null then raise exception 'aldeia/edifício inválido'; end if;
  v.data := private.tick_data(v.data);
  lvl := (v.data->'b'->>p_building)::int
       + (select count(*) from jsonb_array_elements(v.data->'buildQ') q where q->>'b' = p_building);
  if lvl >= (cfg->>'max')::int then raise exception 'nível máximo'; end if;
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if (v.data->'b'->>k)::int < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  cost := array[round((cfg->'cost'->>0)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>1)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>2)::numeric * power(1.26,lvl))];
  if (v.data->'res'->>0)::numeric < cost[1] or (v.data->'res'->>1)::numeric < cost[2]
     or (v.data->'res'->>2)::numeric < cost[3] then raise exception 'recursos insuficientes'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric-cost[1], (v.data->'res'->>1)::numeric-cost[2],
    (v.data->'res'->>2)::numeric-cost[3]]));
  dur := (cfg->>'t')::numeric * 60 * power(1.2,lvl) * power(1.05, -(v.data->'b'->>'main')::int) / speed;
  start_ms := coalesce((select max((q->>'end')::bigint)
    from jsonb_array_elements(v.data->'buildQ') q), private.now_ms());
  v.data := jsonb_set(v.data, '{buildQ}', (v.data->'buildQ') ||
    jsonb_build_array(jsonb_build_object('b',p_building,'end',start_ms + (dur*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'ends', start_ms + (dur*1000)::bigint);
end $$;

create or replace function public.train(p_village bigint, p_unit text, p_qty int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; cfg jsonb := private.units()->p_unit;
  cost numeric[]; per numeric; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found or cfg is null or p_qty <= 0 then raise exception 'pedido inválido'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(cfg->'req') loop
    if (v.data->'b'->>k)::int < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  cost := array[(cfg->'cost'->>0)::numeric*p_qty,(cfg->'cost'->>1)::numeric*p_qty,
                (cfg->'cost'->>2)::numeric*p_qty];
  if (v.data->'res'->>0)::numeric < cost[1] or (v.data->'res'->>1)::numeric < cost[2]
     or (v.data->'res'->>2)::numeric < cost[3] then raise exception 'recursos insuficientes'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric-cost[1], (v.data->'res'->>1)::numeric-cost[2],
    (v.data->'res'->>2)::numeric-cost[3]]));
  per := (cfg->>'t')::numeric * 60 * power(0.94,(v.data->'b'->>'barracks')::int) / speed;
  v.data := jsonb_set(v.data, '{trainQ}', (v.data->'trainQ') || jsonb_build_array(
    jsonb_build_object('unit',p_unit,'left',p_qty,'per',per,
      'next', private.now_ms() + (per*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as levels,
        coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
                    from jsonb_array_elements(
                      coalesce(v.data->'stationed_support','[]'::jsonb)) s),0)::int
          as stationed_support_genin
        into r
        from private.villages v left join private.players p on p.user_id = v.owner
       where v.x = xx and v.y = yy;
      if found then out := out || jsonb_build_array(to_jsonb(r));
      elsif private.seeded_abandoned(xx,yy) then
        out := out || jsonb_build_array(jsonb_build_object(
          'x',xx,'y',yy,'name','Aldeia abandonada','owner',null,
          'points', 30 + ((xx*yy)%3)*((xx*yy)%3)*2 + ((xx*yy)%3)*3,
          'levels', 6 + (xx*yy)%3, 'stationed_support_genin', 0));
      end if;
    end loop;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object(
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'genin', coalesce((m.troops->>'genin')::int,0),
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms)
    order by m.arrive_ms), '[]'::jsonb)
  into marches
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  where not m.done and (m.meta->>'abandoned_support')::boolean
    and tv.x between p_x-7 and p_x+7 and tv.y between p_y-5 and p_y+5;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches);
end $$;

revoke all on function public.register_with_invite(text,text),
  public.create_invite(), public.get_state(),
  public.build(bigint,text), public.train(bigint,text,int),
  public.map_around(int,int) from public, anon;
grant execute on function public.register_with_invite(text,text),
  public.create_invite(), public.get_state(),
  public.build(bigint,text), public.train(bigint,text,int),
  public.map_around(int,int) to authenticated;
