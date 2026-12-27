-- Império Shinobi — migration 008: tropas (promoção 1 pra 1, ANBU espião, Sannin)
-- Genin recruta direto; Chunin/Jonin/ANBU só promoção sacrificando 1 do anterior
-- + recursos + tempo (fila trainQ). Sannin não fabricável: 2% Jonin veterano.
create table if not exists private.anbu_posts(
  id bigint generated always as identity primary key,
  owner uuid not null, from_v bigint not null references private.villages(id),
  x int not null, y int not null, arrive_ms bigint not null,
  active boolean not null default true);
alter table private.anbu_posts enable row level security;
revoke all on private.anbu_posts from public, anon, authenticated;

create or replace function private.units() returns jsonb language sql immutable as $$
  select '{"genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1}},
           "chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5}},
           "jonin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15}},
           "anbu":{"atk":40,"def":40,"spd":9,"loot":0,"pop":2,"cost":[400,300,400],"t":60,"from":"jonin"},
           "sannin":{"atk":600,"def":400,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0,"jonin":0,"anbu":0,"sannin":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100) $$;

-- pontos da aldeia (mesma fórmula do mapa/cliente)
create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall')
      and e.value ~ '^-?[0-9]+$'), 0) $$;

create or replace function private.farm_cap(d jsonb) returns int
language sql immutable as $$
  select round(240 * power(1.172, greatest(0, coalesce((d->'b'->>'farm')::int,1) - 1)))::int $$;

-- população ocupada: edifícios (níveis + fila) + tropas em casa, em treino
-- e em marcha da aldeia (ida e retorno contam; apoio estacionado em outra
-- aldeia já virou tropa da casa lá — limitação conhecida do apoio atual)
create or replace function private.pop_used(p_village bigint, d jsonb) returns int
language plpgsql stable as $$
declare total int := 0; k text; q jsonb; m record;
begin
  for k in select jsonb_object_keys(private.buildings()) loop
    total := total + coalesce((private.buildings()->k->>'pop')::int,0)
      * coalesce((d->'b'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'buildQ','[]'::jsonb)) loop
    total := total + coalesce((private.buildings()->(q->>'b')->>'pop')::int,0);
  end loop;
  for k in select jsonb_object_keys(private.units()) loop
    total := total + coalesce((private.units()->k->>'pop')::int,1)
      * coalesce((d->'troops'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'trainQ','[]'::jsonb)) loop
    total := total + coalesce((private.units()->(q->>'unit')->>'pop')::int,1)
      * coalesce((q->>'left')::int,0);
  end loop;
  for m in select troops from private.marches
            where not done and owner is not null
              and ((from_v = p_village and kind in ('attack','support'))
                or (to_v = p_village and kind = 'return')) loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  return total;
end $$;
revoke all on function private.village_points(jsonb), private.farm_cap(jsonb),
  private.pop_used(bigint,jsonb) from public, anon, authenticated;

-- abandonada nova: força pela distância ao jogador mais próximo + idade do
-- mundo (início 2026-12-26). Perto (<=15): 0-12 Genin, muralha 0-1, farm do
-- dia 1 viável. Longe: até ~40 Genin + idade, edifícios até ~1.000 pts.
create or replace function private.ensure_abandoned(px int, py int) returns bigint
language plpgsql as $$
declare vid bigint; d jsonb; h int; dist_p numeric; age_d numeric;
  genin_n int; wall_n int; tier int;
begin
  select id into vid from private.villages where x = px and y = py;
  if vid is not null or not private.seeded_abandoned(px, py) then return vid; end if;
  h := abs(hashtextextended(px::text || ':' || py::text, 7)) % 100;
  select min(sqrt(power(v.x-px,2)+power(v.y-py,2))) into dist_p
    from private.villages v where v.owner is not null;
  dist_p := coalesce(dist_p, 999);
  age_d := greatest(0, (private.now_ms() - 1798243200000) / 86400000.0);
  if dist_p <= 15 then tier := 0;
  elsif dist_p <= 30 then tier := 1;
  else tier := 2; end if;
  genin_n := case tier when 0 then h % 13
                       when 1 then 4 + (h % 21) + least(10, floor(age_d)::int)
                       else 10 + (h % 31) + least(20, floor(age_d)::int) end;
  wall_n := case tier when 0 then h % 2 when 1 then h % 3 else 1 + (h % 3) end;
  d := private.fresh_village();
  d := jsonb_set(d, '{res}', jsonb_build_array(800,800,800));
  d := jsonb_set(d, '{troops}', jsonb_build_object('genin', genin_n, 'chunin', 0, 'jonin', 0, 'anbu', 0, 'sannin', 0));
  d := jsonb_set(d, '{b}', case tier
    when 0 then jsonb_build_object('main',1,'barracks',0,'wood',1,'clay',1,'iron',1,
                  'farm',1,'warehouse',1,'wall',wall_n)
    when 1 then jsonb_build_object('main',3,'barracks',2,'wood',5,'clay',5,'iron',4,
                  'farm',3,'warehouse',4,'wall',wall_n)
    else jsonb_build_object('main',6,'barracks',4,'wood',9,'clay',9,'iron',8,
                  'farm',7,'warehouse',7,'wall',wall_n) end);
  d := d || jsonb_build_object('abandoned', true, 'trainQ', '[]'::jsonb,
    'stationed_support', '[]'::jsonb, 'support_cooldown_until', 0);
  insert into private.villages(owner, name, x, y, data)
    values (null, 'Aldeia abandonada', px, py, d)
    on conflict (x, y) do nothing returning id into vid;
  if vid is null then select id into vid from private.villages where x = px and y = py; end if;
  return vid;
end $$;

create or replace function private.dispatch_abandoned_support(
  p_attack_march bigint, p_target bigint, p_attack_troops jsonb,
  p_attack_arrive bigint, p_attack_dist numeric)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare
  tv record; cand record; k text;
  atk_power numeric := 0; atk_troops int := 0; own_def numeric;
  scarcity numeric; ramp numeric; budget_def numeric; cap_def numeric; abs_cap int;
  desired int; sent_total int := 0; supporters int := 0; send_n int;
  home_n int; reserve_n int; dist numeric; arrive bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  xx int; yy int; search_r int;
begin
  select * into tv from private.villages where id = p_target and owner is null for update;
  if not found then return jsonb_build_object('genin',0,'supporters',0); end if;
  tv.data := private.tick_data(tv.data);
  tv.data := jsonb_set(tv.data, '{trainQ}', '[]'::jsonb); -- nunca renova

  for k in select jsonb_object_keys(p_attack_troops) loop
    atk_power := atk_power + coalesce((private.units()->k->>'atk')::numeric,0)
      * greatest(0,(p_attack_troops->>k)::int);
    atk_troops := atk_troops + greatest(0,(p_attack_troops->>k)::int);
  end loop;
  if atk_power <= 0 then return jsonb_build_object('genin',0,'supporters',0); end if;

  own_def := (20 + 50 * coalesce((tv.data->'b'->>'wall')::int,0)
    + 25 * coalesce((tv.data->'troops'->>'genin')::int,0)
    + 35 * coalesce((tv.data->'troops'->>'chunin')::int,0))
    * power(1.037, coalesce((tv.data->'b'->>'wall')::int,0));
  -- apoio já estacionado/a caminho conta para o teto (sem empilhar infinito)
  own_def := own_def + 25 * power(1.037, coalesce((tv.data->'b'->>'wall')::int,0)) * (
    coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
      from jsonb_array_elements(coalesce(tv.data->'stationed_support','[]'::jsonb)) s),0)
    + coalesce((select sum(coalesce((m.troops->>'genin')::int,0))
      from private.marches m where m.to_v = tv.id and not m.done
        and (m.meta->>'abandoned_support')::boolean),0));

  scarcity := private.abandoned_scarcity(tv.x, tv.y);
  -- Limiar: apoio só conforme as abandonadas vão acabando. Até 30% da
  -- região ter acabado, ZERO apoio (regra do João: nada no início).
  if scarcity <= 0.30 then
    update private.villages set data = tv.data where id = tv.id;
    return jsonb_build_object('genin',0,'supporters',0,
      'scarcity',round(scarcity,3),'ramp',0);
  end if;
  ramp := least(1, (scarcity - 0.30) / 0.70);
  budget_def := atk_power * 0.26 * ramp * ramp;
  cap_def := atk_power * (0.80 + 0.30 * ramp);
  abs_cap := round(20 * ramp * ramp)::int;
  desired := floor(least(budget_def, greatest(0, cap_def - own_def))
    / (25 * power(1.037, coalesce((tv.data->'b'->>'wall')::int,0))))::int;
  desired := least(desired, abs_cap);
  if desired <= 0 then
    update private.villages set data = tv.data where id = tv.id;
    return jsonb_build_object('genin',0,'supporters',0,
      'scarcity',round(scarcity,3),'ramp',round(ramp,3));
  end if;

  -- Materializa vizinhas semeadas que conseguem chegar antes do ataque.
  search_r := least(8, greatest(3, ceil(p_attack_dist)::int));
  for yy in greatest(450, tv.y - search_r)..least(549, tv.y + search_r) loop
    for xx in greatest(450, tv.x - search_r)..least(549, tv.x + search_r) loop
      if not (xx = tv.x and yy = tv.y) then
        perform private.ensure_abandoned(xx, yy);
      end if;
    end loop;
  end loop;

  for cand in
    select v.*, sqrt(power(v.x - tv.x,2) + power(v.y - tv.y,2)) as dist
    from private.villages v
    where v.owner is null and v.id <> tv.id
      and sqrt(power(v.x - tv.x,2) + power(v.y - tv.y,2)) <= search_r
      and coalesce((v.data->'troops'->>'genin')::int,0) > 0
      and coalesce((v.data->>'support_cooldown_until')::bigint,0) <= private.now_ms()
    order by dist, v.id
    for update
  loop
    exit when sent_total >= desired or supporters >= 3;
    dist := cand.dist;
    arrive := private.now_ms() + (dist * 18 * 60000 / speed)::bigint;
    if arrive > p_attack_arrive - 60000 then continue; end if; -- chega antes
    cand.data := private.tick_data(cand.data);
    cand.data := jsonb_set(cand.data, '{trainQ}', '[]'::jsonb); -- nunca renova
    home_n := coalesce((cand.data->'troops'->>'genin')::int,0);
    reserve_n := greatest(3, ceil(home_n / 2.0)::int);
    send_n := least(desired - sent_total,
                    floor(home_n * 0.40)::int,
                    greatest(0, home_n - reserve_n));
    if send_n <= 0 then continue; end if;
    cand.data := jsonb_set(cand.data, '{troops,genin}', to_jsonb(home_n - send_n));
    cand.data := jsonb_set(cand.data, '{support_cooldown_until}',
      to_jsonb(private.now_ms() + 12 * 3600 * 1000));
    update private.villages set data = cand.data where id = cand.id;
    insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
    values (null, cand.id, tv.id, 'support',
      jsonb_build_object('genin', send_n), private.now_ms(), arrive,
      jsonb_build_object('abandoned_support', true, 'linked_march', p_attack_march,
        'from_x', cand.x, 'from_y', cand.y, 'to_x', tv.x, 'to_y', tv.y,
        'scarcity', round(scarcity,3)));
    sent_total := sent_total + send_n;
    supporters := supporters + 1;
  end loop;

  update private.villages set data = tv.data where id = tv.id;
  return jsonb_build_object('genin', sent_total, 'supporters', supporters,
    'scarcity', round(scarcity,3), 'desired', desired);
end $$;
revoke all on function private.dispatch_abandoned_support(bigint,bigint,jsonb,bigint,numeric)
  from public, anon, authenticated;

-- ===== 004: report 4 args + process_due_events =====

create or replace function private.process_due_events() returns int
language plpgsql security definer set search_path = private, public as $$
declare m record; fv record; tv record; troops jsonb; k text;
  atk numeric; def numeric; win boolean; ratio numeric;
  atk_loss numeric; def_loss numeric; survivors jsonb; loot_cap numeric;
  loot numeric[]; total numeric; dist numeric; spd numeric; n int := 0;
  speed numeric := (select world_speed from private.game_config where id = 1);
  stationed jsonb; entry jsonb; support_total int; support_survivors int;
  support_homes int; own_total int; support_note text; linked_done boolean;
  surv_n int; sannin_note text := '';
  -- parâmetros reais da batalha p/ o motor top-down (migration 004)
  def_troops_before jsonb; battle jsonb; luck_f numeric; morale_f numeric; atk_pts numeric; def_pts numeric;
  atk_owner_name text; def_owner_name text;
begin
  for m in select * from private.marches
            where not done and arrive_ms <= private.now_ms()
            order by arrive_ms, id for update skip locked loop
    update private.marches set done = true where id = m.id;
    select * into fv from private.villages where id = m.from_v for update;
    select * into tv from private.villages where id = m.to_v for update;
    fv.data := private.tick_data(fv.data); tv.data := private.tick_data(tv.data);
    if fv.owner is null then fv.data := jsonb_set(fv.data,'{trainQ}','[]'::jsonb); end if;
    if tv.owner is null then tv.data := jsonb_set(tv.data,'{trainQ}','[]'::jsonb); end if;
    troops := m.troops;
    if m.kind = 'return' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>0)::numeric + coalesce((m.loot->>0)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>1)::numeric + coalesce((m.loot->>1)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>2)::numeric + coalesce((m.loot->>2)::numeric,0))]));
    elsif m.kind = 'spy' then
      -- Espionagem estilo TW: só ANBU defensor mata ANBU; defensor com o dobro
      -- anula (todos morrem, sem relatório); moral/noite/sorte não afetam.
      -- Sobreviventes: >=1 tropas; >=50% recursos; >=70% construções; >90% tropas fora.
      declare atk_anbu int := coalesce((troops->>'anbu')::int,0);
        def_anbu int := coalesce((tv.data->'troops'->>'anbu')::int,0);
        surv int; frac numeric; intel text; away text;
      begin
        if def_anbu >= 2 * atk_anbu and def_anbu > 0 then surv := 0;
        elsif def_anbu = 0 then surv := atk_anbu;
        else surv := greatest(0, floor(atk_anbu *
          (1 - power(def_anbu::numeric / (2 * atk_anbu), 1.5)))::int);
        end if;
        frac := case when atk_anbu > 0 then surv::numeric / atk_anbu else 0 end;
        if surv = 0 then
          perform private.report(m.owner, 'ANBU capturado',
            'Seus ' || atk_anbu || ' ANBU foram pegos espionando ' || tv.name
            || ' (' || tv.x || '|' || tv.y || ') e nenhum voltou. Sem relatório.');
          if tv.owner is not null then
            perform private.report(tv.owner, 'Espião capturado',
              'Seus ANBU capturaram ' || atk_anbu || ' espião(ões) de ' || fv.name
              || ' (' || fv.x || '|' || fv.y || ').');
          end if;
        else
          intel := tv.name || ' (' || tv.x || '|' || tv.y || ') — Tropas em casa: '
            || (tv.data->'troops')::text;
          if frac >= 0.50 then
            intel := intel || ' · Recursos: ' || (tv.data->'res')::text; end if;
          if frac >= 0.70 then
            intel := intel || ' · Construções: ' || (tv.data->'b')::text; end if;
          if frac > 0.90 then
            select coalesce(string_agg(mm.kind || ' ' || mm.troops::text
              || ' chega ' || to_char(to_timestamp(mm.arrive_ms/1000.0),'DD/MM HH24:MI'), '; '),
              'nenhuma') into away
              from private.marches mm
             where not mm.done and (mm.from_v = tv.id or mm.to_v = tv.id);
            intel := intel || ' · Tropas fora/marchas: ' || away; end if;
          perform private.report(m.owner, 'Relatório de espionagem',
            intel || '. ANBU: ' || surv || '/' || atk_anbu
            || ' sobreviveram. Sem dano causado.');
          if surv < atk_anbu and tv.owner is not null then
            perform private.report(tv.owner, 'Espionagem detectada',
              'Seus ANBU mataram ' || (atk_anbu - surv) || ' espião(ões) de '
              || fv.name || ' (' || fv.x || '|' || fv.y || '), mas alguns escaparam.');
          end if;
          dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
          values (m.owner, m.to_v, m.from_v, 'return',
            jsonb_build_object('anbu', surv), private.now_ms(),
            private.now_ms() + (dist * 9 * 60000 / speed)::bigint);
        end if;
      end;
    elsif m.kind = 'support' and coalesce((m.meta->>'abandoned_support')::boolean,false) then
      select done into linked_done from private.marches
       where id = (m.meta->>'linked_march')::bigint;
      if linked_done is distinct from false then
        -- ataque ligado já resolveu: apoio volta direto para casa
        dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
        insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
        values (null, m.to_v, m.from_v, 'return', troops, private.now_ms(),
          private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
          jsonb_build_object('abandoned_support_return', true));
      else
        stationed := coalesce(tv.data->'stationed_support','[]'::jsonb)
          || jsonb_build_array(jsonb_build_object(
            'from_v', m.from_v, 'from_x', fv.x, 'from_y', fv.y,
            'troops', troops, 'linked_march', (m.meta->>'linked_march')::bigint,
            'arrive_ms', m.arrive_ms));
        tv.data := jsonb_set(tv.data, '{stationed_support}', stationed);
      end if;
    elsif m.kind = 'support' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      perform private.report(tv.owner, 'Apoio chegou', 'Reforços chegaram a ' || tv.name || '.');
    else
      stationed := coalesce(tv.data->'stationed_support','[]'::jsonb);
      support_total := coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
        from jsonb_array_elements(stationed) s),0);
      support_homes := jsonb_array_length(stationed);
      own_total := coalesce((select sum(value::int) from jsonb_each_text(tv.data->'troops')),0);
      atk := 0; def := 20 + 50 * (tv.data->'b'->>'wall')::int;
      for k in select jsonb_object_keys(troops) loop
        atk := atk + (private.units()->k->>'atk')::numeric * (troops->>k)::int; end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        def := def + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int; end loop;
      def := def + 25 * support_total;
      def := def * power(1.037, (tv.data->'b'->>'wall')::int);
      def_troops_before := tv.data->'troops';
      luck_f := 0.75 + random() * 0.5;
      -- moral (fórmula do protótipo local): abandonada/própria = 100%;
      -- jogador menor: min(1, max(0.30, 3*pts_def/pts_atk + 0.3))
      if tv.owner is null or tv.owner = m.owner then morale_f := 1;
      else
        select coalesce(sum(private.village_points(vv.data)),0) into atk_pts
          from private.villages vv where vv.owner = m.owner;
        def_pts := private.village_points(tv.data);
        morale_f := least(1, greatest(0.30, 3 * def_pts / greatest(1,atk_pts) + 0.3));
      end if;
      atk := atk * luck_f * morale_f;
      win := atk > def; ratio := case when win then def / nullif(atk,0) else atk / nullif(def,0) end;
      atk_loss := case when win then power(ratio, 1.5) else 1 end;
      def_loss := case when win then 1 else power(ratio, 1.5) end;
      survivors := '{}'::jsonb; loot_cap := 0;
      for k in select jsonb_object_keys(troops) loop
        survivors := jsonb_set(survivors, array[k],
          to_jsonb(floor((troops->>k)::int * (1 - atk_loss))::int));
        loot_cap := loot_cap + floor((troops->>k)::int * (1 - atk_loss))
          * (private.units()->k->>'loot')::numeric;
      end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(floor((tv.data->'troops'->>k)::int * (1 - def_loss))::int));
      end loop;
      -- apoio estacionado: mesma fração de perda; sobrevivente volta p/ casa
      support_survivors := 0;
      for entry in select value from jsonb_array_elements(stationed) loop
        surv_n := floor(coalesce((entry->'troops'->>'genin')::int,0) * (1 - def_loss))::int;
        support_survivors := support_survivors + surv_n;
        if surv_n > 0 then
          dist := sqrt(power(tv.x - (entry->>'from_x')::int,2)
                     + power(tv.y - (entry->>'from_y')::int,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
          values (null, tv.id, (entry->>'from_v')::bigint, 'return',
            jsonb_build_object('genin', surv_n), private.now_ms(),
            private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
            jsonb_build_object('abandoned_support_return', true));
        end if;
      end loop;
      tv.data := jsonb_set(tv.data, '{stationed_support}', '[]'::jsonb);
      loot := array[0,0,0]::numeric[];
      if win then
        total := greatest(1, (tv.data->'res'->>0)::numeric + (tv.data->'res'->>1)::numeric + (tv.data->'res'->>2)::numeric);
        for i in 1..3 loop
          loot[i] := least((tv.data->'res'->>(i-1))::numeric,
                            floor(loot_cap * (tv.data->'res'->>(i-1))::numeric / total));
        end loop;
        tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
          (tv.data->'res'->>0)::numeric - loot[1],
          (tv.data->'res'->>1)::numeric - loot[2],
          (tv.data->'res'->>2)::numeric - loot[3]]));
      end if;
      -- Sannin: Jonin veterano, 2% por batalha vencida c/ perdas inimigas >=10, cap 3/aldeia
      sannin_note := '';
      if win and coalesce((survivors->>'jonin')::int,0) > 0
         and own_total + support_total >= 10
         and coalesce((fv.data->'troops'->>'sannin')::int,0)
             + coalesce((survivors->>'sannin')::int,0) < 3
         and random() < 0.02 then
        survivors := jsonb_set(survivors, '{jonin}', to_jsonb((survivors->>'jonin')::int - 1));
        survivors := jsonb_set(survivors, '{sannin}',
          to_jsonb(coalesce((survivors->>'sannin')::int,0) + 1));
        sannin_note := ' Um Jonin veterano se tornou SANNIN!';
      end if;
      support_note := case
        when support_total > 0 then ' Reforço de aldeias abandonadas vizinhas: '
          || support_total || ' Genin de ' || support_homes || ' aldeia(s); '
          || support_survivors || ' sobreviveu(ram) e voltou(ram) para casa.'
        when tv.owner is null and own_total = 0 then
          ' Sem tropa própria e sem apoio de vizinha: só a muralha/base defendeu.'
        else '' end;
      select name into atk_owner_name from private.players where user_id = m.owner;
      select name into def_owner_name from private.players where user_id = tv.owner;
      battle := jsonb_build_object(
        'v', 1,
        'seed', ((m.id * 1103515245 + m.arrive_ms / 1000) % 2147483647)::bigint,
        'march_id', m.id, 'at_ms', m.arrive_ms, 'win', win,
        'wall', (tv.data->'b'->>'wall')::int,
        'luck', round(luck_f, 3), 'morale', round(morale_f, 3),
        'loot', to_jsonb(loot),
        'attacker', jsonb_build_object(
          'village', fv.name, 'x', fv.x, 'y', fv.y, 'owner', atk_owner_name,
          'troops', troops, 'survivors', survivors,
          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(survivors))),
        'defender', jsonb_build_object(
          'village', tv.name, 'x', tv.x, 'y', tv.y, 'owner', def_owner_name,
          'troops', def_troops_before, 'survivors', tv.data->'troops',
          'support_genin', support_total, 'support_homes', support_homes,
          'support_survivors', support_survivors,
          'total', own_total + support_total,
          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'))
            + support_survivors));
      perform private.report(m.owner, case when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || sannin_note,
        battle || jsonb_build_object('viewer_side', 'attacker'));
      if tv.owner is not null and tv.owner <> m.owner then
        perform private.report(tv.owner, case when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || ' (' || tv.x || '|' || tv.y || '). Saque: ' ||
          loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      dist := sqrt(power(tv.x - fv.x, 2) + power(tv.y - fv.y, 2));
      select max((private.units()->key->>'spd')::numeric) into spd
        from jsonb_object_keys(troops) as key where (troops->>key)::int > 0;
      if exists (select 1 from jsonb_each_text(survivors) where value::int > 0) then
        insert into private.marches(owner, from_v, to_v, kind, troops, loot, depart_ms, arrive_ms)
        values (m.owner, m.to_v, m.from_v, 'return',
          (select jsonb_object_agg(key, value::int) from jsonb_each_text(survivors) where value::int > 0),
          to_jsonb(loot), private.now_ms(),
          private.now_ms() + (dist * coalesce(spd,10) * 60000 / speed)::bigint);
      end if;
    end if;
    update private.villages set data = fv.data where id = fv.id;
    update private.villages set data = tv.data where id = tv.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.process_due_events() from public, anon, authenticated;

-- ===== 003: public.march alinhado =====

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
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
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
  if coalesce((cfg->>'pop')::int,0) > 0
     and private.pop_used(v.id, v.data) + (cfg->>'pop')::int > private.farm_cap(v.data)
  then raise exception 'população insuficiente — melhore a Fazenda'; end if;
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
  if p_unit <> 'genin' then raise exception 'só Genin recruta direto — promova 1 pra 1'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(cfg->'req') loop
    if (v.data->'b'->>k)::int < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  if private.pop_used(v.id, v.data) + coalesce((cfg->>'pop')::int,1) * p_qty
       > private.farm_cap(v.data)
  then raise exception 'população insuficiente — melhore a Fazenda'; end if;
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
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts);
end $$;

revoke all on function public.get_state(), public.build(bigint,text),
  public.train(bigint,text,int), public.map_around(int,int) from public, anon;
grant execute on function public.get_state(), public.build(bigint,text),
  public.train(bigint,text,int), public.map_around(int,int) to authenticated;

create or replace function public.promote(p_village bigint, p_from text, p_qty int)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target text; cfg jsonb; cost numeric[]; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  target := case p_from when 'genin' then 'chunin' when 'chunin' then 'jonin'
            when 'jonin' then 'anbu' else null end;
  if target is null or p_qty <= 0 then raise exception 'promoção inválida'; end if;
  cfg := private.units()->target;
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if (v.data->'b'->>k)::int < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  if coalesce((v.data->'troops'->>p_from)::int,0) < p_qty then
    raise exception 'ninjas insuficientes para sacrificar'; end if;
  if private.pop_used(v.id, v.data)
     + (coalesce((cfg->>'pop')::int,1) - coalesce((private.units()->p_from->>'pop')::int,1)) * p_qty
     > private.farm_cap(v.data)
  then raise exception 'população insuficiente — melhore a Fazenda'; end if;
  cost := array[(cfg->'cost'->>0)::numeric*p_qty,(cfg->'cost'->>1)::numeric*p_qty,
                (cfg->'cost'->>2)::numeric*p_qty];
  if (v.data->'res'->>0)::numeric < cost[1] or (v.data->'res'->>1)::numeric < cost[2]
     or (v.data->'res'->>2)::numeric < cost[3] then raise exception 'recursos insuficientes'; end if;
  v.data := jsonb_set(v.data, array['troops',p_from],
    to_jsonb((v.data->'troops'->>p_from)::int - p_qty));
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric-cost[1], (v.data->'res'->>1)::numeric-cost[2],
    (v.data->'res'->>2)::numeric-cost[3]]));
  v.data := jsonb_set(v.data, '{trainQ}', (v.data->'trainQ') || jsonb_build_array(
    jsonb_build_object('unit',target,'left',p_qty,
      'per',(cfg->>'t')::numeric*60/speed,
      'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok',true,'target',target);
end $$;

create or replace function public.spy(p_village bigint, p_x int, p_y int, p_qty int default 1)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target_id bigint; dist numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if p_qty <= 0 or coalesce((v.data->'troops'->>'anbu')::int,0) < p_qty then
    raise exception 'ANBU insuficientes'; end if;
  select id into target_id from private.villages where x = p_x and y = p_y;
  if target_id is null then target_id := private.ensure_abandoned(p_x, p_y); end if;
  if target_id is null then raise exception 'não há aldeia nesse campo'; end if;
  if target_id = v.id then raise exception 'destino é a própria aldeia'; end if;
  v.data := jsonb_set(v.data, '{troops,anbu}', to_jsonb((v.data->'troops'->>'anbu')::int - p_qty));
  update private.villages set data = v.data where id = v.id;
  dist := sqrt(power(p_x - v.x,2) + power(p_y - v.y,2));
  arrive := private.now_ms() + (dist * 9 * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
  values (uid, v.id, target_id, 'spy', jsonb_build_object('anbu',p_qty), private.now_ms(), arrive)
  returning id into mid;
  return jsonb_build_object('ok',true,'march',mid,'arrive',arrive);
end $$;

create or replace function public.anbu_post(p_village bigint, p_x int, p_y int)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; dist numeric; arrive bigint; pid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  if p_x < 450 or p_x > 549 or p_y < 450 or p_y > 549 then
    raise exception 'fora do mundo'; end if;
  if exists (select 1 from private.villages where x = p_x and y = p_y)
     or private.seeded_abandoned(p_x,p_y) then
    raise exception 'posicione em campo livre'; end if;
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if coalesce((v.data->'troops'->>'anbu')::int,0) < 1 then
    raise exception 'sem ANBU em casa'; end if;
  v.data := jsonb_set(v.data, '{troops,anbu}', to_jsonb((v.data->'troops'->>'anbu')::int - 1));
  update private.villages set data = v.data where id = v.id;
  dist := sqrt(power(p_x - v.x,2) + power(p_y - v.y,2));
  arrive := private.now_ms() + (dist * 9 * 60000 / speed)::bigint;
  insert into private.anbu_posts(owner, from_v, x, y, arrive_ms)
  values (uid, v.id, p_x, p_y, arrive) returning id into pid;
  return jsonb_build_object('ok',true,'post',pid,'arrive',arrive);
end $$;

create or replace function public.anbu_recall(p_post bigint)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); ap record; v record; dist numeric; arrive bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into ap from private.anbu_posts
   where id = p_post and owner = uid and active for update;
  if not found then raise exception 'posto inválido'; end if;
  select * into v from private.villages where id = ap.from_v;
  update private.anbu_posts set active = false where id = ap.id;
  dist := sqrt(power(ap.x - v.x,2) + power(ap.y - v.y,2));
  arrive := private.now_ms() + (dist * 9 * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
  values (uid, ap.from_v, ap.from_v, 'return', '{"anbu":1}'::jsonb,
          private.now_ms(), arrive);
  return jsonb_build_object('ok',true,'arrive',arrive);
end $$;

revoke all on function public.promote(bigint,text,int), public.spy(bigint,int,int,int),
  public.anbu_post(bigint,int,int), public.anbu_recall(bigint) from public, anon;
grant execute on function public.promote(bigint,text,int), public.spy(bigint,int,int,int),
  public.anbu_post(bigint,int,int), public.anbu_recall(bigint) to authenticated;
