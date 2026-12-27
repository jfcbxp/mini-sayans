-- Império Shinobi — migração 009: ataque/apoio inimigo incoming (estilo TW)
-- O defensor vê origem, destino e horário de chegada, SEM as tropas.
-- Espionagem (spy) NÃO aparece. ANBU posicionado continua revelando tropas
-- via revealed_marches (map_around). Só create/replace de funções:
-- nenhum dado é alterado, aldeias existentes intactas.

create or replace function private.incoming_marches(p_uid uuid) returns jsonb
language sql stable security definer set search_path = private, public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'kind', m.kind,
      'from_v', m.from_v, 'to_v', m.to_v,
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'from_name', fv.name, 'to_name', tv.name,
      'from_owner', p.name,
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms)
    order by m.arrive_ms), '[]'::jsonb)
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  left join private.players p on p.user_id = m.owner
  where not m.done
    and m.kind in ('attack','support')
    and m.owner is not null and m.owner <> p_uid
    and tv.owner = p_uid;
$$;
revoke all on function private.incoming_marches(uuid) from public, anon, authenticated;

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
    'build', private.buildings(), 'units', private.units(),
    'anbu_posts', coalesce((select jsonb_agg(to_jsonb(ap) order by ap.id)
      from private.anbu_posts ap where ap.owner = uid and ap.active), '[]'::jsonb),
    'incoming', private.incoming_marches(uid),
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
end $$;


create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb; revealed jsonb; posts jsonb;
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
          'points', 30 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2)*5,
          'levels', 6 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2), 'stationed_support_genin', 0));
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
  select coalesce(jsonb_agg(jsonb_build_object(
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'kind', m.kind, 'troops', m.troops,
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms) order by m.arrive_ms), '[]'::jsonb)
  into revealed
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  where not m.done and m.owner is distinct from auth.uid()
    and exists (select 1 from private.anbu_posts ap
      where ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
        or ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5);
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

revoke all on function public.get_state(), public.map_around(int,int) from public, anon;
grant execute on function public.get_state(), public.map_around(int,int) to authenticated;
