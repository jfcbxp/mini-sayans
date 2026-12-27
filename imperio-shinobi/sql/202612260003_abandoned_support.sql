-- Império Shinobi — abandonadas se reforçam (NÃO executar sem aprovação do João)
-- Regras do João:
--  * vizinhas abandonadas enviam apoio real quando uma é atacada, mas SÓ
--    conforme elas vão acabando: escassez regional <= 30% = apoio ZERO
--    (nada no início, nem Genin simbólico); acima disso rampa até o teto;
--  * teto claro: nunca impossível de derrotar;
--  * tropa de abandonada NÃO renova/recruta: matou todas, acabou;
--  * sem tropa própria e sem apoio = só muralha/base defende;
--  * apoio sobrevivente volta para a aldeia de origem.

alter table private.marches alter column owner drop not null;
alter table private.marches add column if not exists meta jsonb not null default '{}'::jsonb;
create index if not exists marches_abandoned_support_idx
  on private.marches (to_v, arrive_ms)
  where not done and (meta->>'abandoned_support')::boolean;

-- Estado inicial explícito das abandonadas já materializadas. Limpar trainQ é
-- intencional: abandonada não recruta nem renova tropa em hipótese alguma.
update private.villages
set data = data || jsonb_build_object(
  'abandoned', true,
  'trainQ', '[]'::jsonb,
  'stationed_support', coalesce(data->'stationed_support', '[]'::jsonb),
  'support_cooldown_until', coalesce((data->>'support_cooldown_until')::bigint, 0))
where owner is null;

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
  d := jsonb_set(d, '{troops}', jsonb_build_object('genin', genin_n, 'chunin', 0));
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

-- Escassez regional 0..1 num raio de 15 campos.
-- "Restante" = campo semeado ainda não tomado por jogador e com tropa própria
-- (não materializada conta como restante; materializada com zero NÃO conta,
-- porque tropa de abandonada não renova).

create or replace function private.abandoned_scarcity(cx int, cy int) returns numeric
language plpgsql stable as $$
declare xx int; yy int; initial_n int := 0; remaining_n int := 0; v record;
begin
  for yy in greatest(450, cy - 15)..least(549, cy + 15) loop
    for xx in greatest(450, cx - 15)..least(549, cx + 15) loop
      if power(xx - cx, 2) + power(yy - cy, 2) > 225 then continue; end if;
      if not private.seeded_abandoned(xx, yy) then continue; end if;
      initial_n := initial_n + 1;
      select owner, data into v from private.villages where x = xx and y = yy;
      if not found then
        remaining_n := remaining_n + 1;
      elsif v.owner is null and (
        coalesce((v.data->'troops'->>'genin')::int, 0)
        + coalesce((v.data->'troops'->>'chunin')::int, 0) > 0
        or exists (
          select 1 from jsonb_array_elements(
            coalesce(v.data->'stationed_support', '[]'::jsonb)) s
          where coalesce((s->'troops'->>'genin')::int, 0) > 0))
      then
        remaining_n := remaining_n + 1;
      end if;
    end loop;
  end loop;
  if initial_n = 0 then return 1; end if;
  return least(1, greatest(0, 1 - remaining_n::numeric / initial_n));
end $$;
revoke all on function private.abandoned_scarcity(int,int) from public, anon, authenticated;

-- Despacha apoio real das vizinhas. Limiar + rampa (balanceamento simulado):
--  escassez <= 30%               -> apoio ZERO (início do jogo sem reforço)
--  rampa t = (escassez - 0,30) / 0,70, de 0 a 1 conforme as abandonadas acabam
--  orçamento de defesa do apoio = ataque * 26% * t^2
--  defesa total alvo            <= ataque * (80% + 30% * t)
--  teto absoluto                 = 20 * t^2 Genin (máx. 20, só no fim)
--  cada apoiadora manda <=40% da tropa de casa e guarda pelo menos metade
--  (mínimo 3), no máximo 3 apoiadoras, cooldown de 12h por apoiadora.
-- Como o teto absoluto é finito, exército maior sempre acaba vencendo.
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

-- Resolve marchas. Apoio abandonado fica estacionado separado da tropa
-- própria; na batalha sofre a mesma fração de perda da defesa e o
-- sobrevivente marcha de volta para casa. Sem apoio e sem tropa própria,
-- a defesa é só base+muralha.
create or replace function private.process_due_events() returns int
language plpgsql security definer set search_path = private, public as $$
declare m record; fv record; tv record; troops jsonb; k text;
  atk numeric; def numeric; win boolean; ratio numeric;
  atk_loss numeric; def_loss numeric; survivors jsonb; loot_cap numeric;
  loot numeric[]; total numeric; dist numeric; spd numeric; n int := 0;
  speed numeric := (select world_speed from private.game_config where id = 1);
  stationed jsonb; entry jsonb; support_total int; support_survivors int;
  support_homes int; own_total int; support_note text; linked_done boolean;
  surv_n int;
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
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>0)::numeric + (m.loot->>0)::numeric),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>1)::numeric + (m.loot->>1)::numeric),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>2)::numeric + (m.loot->>2)::numeric)]));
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
      own_total := coalesce((tv.data->'troops'->>'genin')::int,0)
                 + coalesce((tv.data->'troops'->>'chunin')::int,0);
      atk := 0; def := 20 + 50 * (tv.data->'b'->>'wall')::int;
      for k in select jsonb_object_keys(troops) loop
        atk := atk + (private.units()->k->>'atk')::numeric * (troops->>k)::int; end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        def := def + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int; end loop;
      def := def + 50 * support_total;
      def := def * power(1.037, (tv.data->'b'->>'wall')::int);
      atk := atk * (0.75 + random() * 0.5) * (case when tv.owner is null or tv.owner = m.owner then 1
        else least(1, greatest(0.30, 3 * private.village_points(tv.data) / greatest(1,
          (select coalesce(sum(private.village_points(vv.data)),0) from private.villages vv
            where vv.owner = m.owner)) + 0.3)) end);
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
      support_note := case
        when support_total > 0 then ' Reforço de aldeias abandonadas vizinhas: '
          || support_total || ' Genin de ' || support_homes || ' aldeia(s); '
          || support_survivors || ' sobreviveu(ram) e voltou(ram) para casa.'
        when tv.owner is null and own_total = 0 then
          ' Sem tropa própria e sem apoio de vizinha: só a muralha/base defendeu.'
        else '' end;
      perform private.report(m.owner, case when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '.' || support_note);
      if tv.owner is not null and tv.owner <> m.owner then
        perform private.report(tv.owner, case when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || '.');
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

-- march: ao atacar abandonada, vizinhas reagem na hora do envio.
create or replace function public.march(p_village bigint, p_x int, p_y int,
  p_kind text, p_troops jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target_id bigint; target_owner uuid;
  k text; dist numeric; spd numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  support jsonb := jsonb_build_object('genin',0,'supporters',0);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(p_troops) loop
    if private.units()->k is null
       or coalesce((v.data->'troops'->>k)::int,0) < (p_troops->>k)::int
       or (p_troops->>k)::int < 0 then raise exception 'tropas insuficientes'; end if;
  end loop;
  select id, owner into target_id, target_owner from private.villages where x = p_x and y = p_y;
  if target_id is null then target_id := private.ensure_abandoned(p_x, p_y); end if;
  if target_id is null then raise exception 'não há aldeia nesse campo'; end if;
  if target_id = v.id then raise exception 'destino é a própria aldeia'; end if;
  if p_kind = 'attack' and target_owner = uid then raise exception 'não ataque a si mesmo'; end if;
  for k in select jsonb_object_keys(p_troops) loop
    v.data := jsonb_set(v.data, array['troops',k],
      to_jsonb((v.data->'troops'->>k)::int - (p_troops->>k)::int));
  end loop;
  update private.villages set data = v.data where id = v.id;
  dist := sqrt(power(p_x - v.x,2) + power(p_y - v.y,2));
  select max((private.units()->key->>'spd')::numeric) into spd
    from jsonb_object_keys(p_troops) as key where (p_troops->>key)::int > 0;
  arrive := private.now_ms() + (dist * spd * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
    values (uid, v.id, target_id, case when p_kind='support' then 'support' else 'attack' end,
            p_troops, private.now_ms(), arrive) returning id into mid;
  if p_kind <> 'support' and target_owner is null then
    support := private.dispatch_abandoned_support(mid, target_id, p_troops, arrive, dist);
  end if;
  return jsonb_build_object('ok', true, 'march', mid, 'arrive', arrive,
    'distance', dist, 'abandoned_support', support);
end $$;

-- map_around: mantém pontos/níveis e expõe apoio abandonado visível
-- (marcha a caminho + estacionado), para o mapa mostrar o reforço.
create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        coalesce((select sum((value::int)*(value::int)*2 + (value::int)*3)
                    from jsonb_each_text(v.data->'b')), 0)::int as points,
        coalesce((select sum(value::int) from jsonb_each_text(v.data->'b')), 0)::int as levels,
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

revoke all on function public.march(bigint,int,int,text,jsonb),
  public.map_around(int,int) from public, anon;
grant execute on function public.march(bigint,int,int,text,jsonb),
  public.map_around(int,int) to authenticated;

-- get_state: marchas do jogador com origem/destino/coordenadas,
-- para desenhar a tropa andando no mapa (posição interpolada no cliente
-- pelo relógio do servidor: depart_ms -> arrive_ms).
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
revoke all on function public.get_state() from public, anon;
grant execute on function public.get_state() to authenticated;
