-- Império Shinobi — migration 006: realinhamento da camada private
-- Causa: login real reproduz get_state -> invalid int "buildQ"; as funções
-- private reais (tick_data/process_due_events etc.) divergem dos arquivos
-- 001+003+004. Esta migration substitui TODA a camada private pela versão
-- dos arquivos, sem tocar tabelas nem dados (aldeia AshenOne preservada).
-- Atualizado pela migration 007 (balanceamento): fresh_village res 800,
-- Genin def 25, Chunin atk 55/def 35, população e moral.
-- Inclui também public.march da 003 (única RPC pública fora da 005),
-- para o alinhamento ficar completo. NÃO executar sem aprovação.

-- ===== 001: base private (now_ms..report 3 args) =====
create or replace function private.now_ms() returns bigint
language sql stable as $$ select floor(extract(epoch from clock_timestamp()) * 1000)::bigint $$;

create or replace function private.hash_code(code text) returns text
language sql immutable as $$ select encode(sha256(convert_to(code, 'UTF8')), 'hex') $$;

create or replace function private.buildings() returns jsonb language sql immutable as $$
  select '{"main":{"max":30,"cost":[90,80,70],"t":25,"pop":5},
           "barracks":{"max":25,"cost":[200,170,90],"t":30,"pop":7,"req":{"main":3}},
           "wood":{"max":30,"cost":[50,60,40],"t":15,"pop":5},
           "clay":{"max":30,"cost":[65,50,40],"t":15,"pop":5},
           "iron":{"max":30,"cost":[75,65,70],"t":18,"pop":6},
           "farm":{"max":30,"cost":[45,40,30],"t":15,"pop":0},
           "warehouse":{"max":30,"cost":[60,50,40],"t":16,"pop":0},
           "wall":{"max":20,"cost":[50,100,20],"t":25,"pop":5,"req":{"barracks":1}}}'::jsonb $$;

create or replace function private.units() returns jsonb language sql immutable as $$
  select '{"genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1}},
           "chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[90,60,90],"t":18,"req":{"barracks":5}}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0}'::jsonb,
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

create or replace function private.prod(l int) returns numeric language sql immutable as $$
  select case when l <= 0 then 0 else round(30 * power(1.163118, l - 1)) end $$;
create or replace function private.cap(l int) returns numeric language sql immutable as $$
  select round(1000 * power(1.229, greatest(0, l - 1))) $$;

-- Produção + filas vencidas pelo relógio do servidor.
create or replace function private.tick_data(d jsonb) returns jsonb
language plpgsql as $$
declare
  t bigint := private.now_ms();
  dt numeric := greatest(0, (t - (d->>'updated')::bigint) / 1000.0);
  speed numeric := (select world_speed from private.game_config where id = 1);
  res numeric[] := array[(d->'res'->>0)::numeric,(d->'res'->>1)::numeric,(d->'res'->>2)::numeric];
  keys text[] := array['wood','clay','iron'];
  q jsonb; newq jsonb; i int; left_n int; next_ms bigint;
begin
  for i in 1..3 loop
    res[i] := least(private.cap((d->'b'->>'warehouse')::int),
      res[i] + private.prod((d->'b'->>keys[i])::int) * speed * dt / 3600);
  end loop;
  d := jsonb_set(d, '{res}', to_jsonb(res));
  d := jsonb_set(d, '{updated}', to_jsonb(t));
  -- fila sequencial: completa em ordem todos os itens já vencidos
  while jsonb_array_length(d->'buildQ') > 0
        and ((d->'buildQ'->0)->>'end')::bigint <= t loop
    q := d->'buildQ'->0;
    d := jsonb_set(d, array['b', q->>'b'], to_jsonb((d->'b'->>(q->>'b'))::int + 1));
    d := jsonb_set(d, '{buildQ}', (d->'buildQ') - 0);
  end loop;
  newq := '[]'::jsonb;
  for q in select value from jsonb_array_elements(d->'trainQ') loop
    left_n := (q->>'left')::int; next_ms := (q->>'next')::bigint;
    while left_n > 0 and next_ms <= t loop
      d := jsonb_set(d, array['troops', q->>'unit'],
        to_jsonb(coalesce((d->'troops'->>(q->>'unit'))::int,0) + 1));
      left_n := left_n - 1; next_ms := next_ms + ((q->>'per')::numeric * 1000)::bigint;
    end loop;
    if left_n > 0 then
      newq := newq || jsonb_build_array(jsonb_set(jsonb_set(q,'{left}',to_jsonb(left_n)),'{next}',to_jsonb(next_ms)));
    end if;
  end loop;
  return jsonb_set(d, '{trainQ}', newq);
end $$;

create or replace function private.seeded_abandoned(x int, y int) returns boolean
language sql immutable as $$
  select (abs(hashtextextended(x::text || ':' || y::text, 0)) % 100) < 9
     and not (abs(x - 500) < 3 and abs(y - 500) < 3) $$;


create or replace function private.free_field_near(cx int, cy int) returns table(x int, y int)
language plpgsql as $$
declare r int; a int; px int; py int;
begin
  for r in 8..25 loop
    for a in 0..39 loop
      px := round(cx + cos(a / 40.0 * 2 * pi()) * r);
      py := round(cy + sin(a / 40.0 * 2 * pi()) * r);
      if px < 450 or px > 549 or py < 450 or py > 549 then continue; end if;
      if not exists (select 1 from private.villages v where v.x = px and v.y = py)
         and not private.seeded_abandoned(px, py)
         and not exists (select 1 from private.invites i
                          where i.x = px and i.y = py and i.used_by is null and i.expires_at > now())
      then return query select px, py; return; end if;
    end loop;
  end loop;
end $$;

create or replace function private.report(acc uuid, title text, body text) returns void
language sql as $$
  insert into private.reports(account, at_ms, title, body)
  select acc, private.now_ms(), title, body where acc is not null $$;

-- Resolve marchas vencidas em ordem de chegada, em transação.

-- ===== 003: ensure_abandoned + scarcity + dispatch (limiar 30%) =====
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

-- ===== 004: report 4 args + process_due_events =====
create or replace function private.report(acc uuid, title text, body text, battle jsonb)
returns void language sql as $$
  insert into private.reports(account, at_ms, title, body, battle)
  select acc, private.now_ms(), title, body, battle where acc is not null $$;
revoke all on function private.report(uuid,text,text,jsonb)
  from public, anon, authenticated;

-- process_due_events idêntica à da migration 003, só capturando os
-- parâmetros da batalha antes das perdas e gravando nos relatórios.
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
      def_troops_before := tv.data->'troops';
      luck_f := 0.75 + random() * 0.5;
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
        loot[1] || '/' || loot[2] || '/' || loot[3] || '.' || support_note,
        battle || jsonb_build_object('viewer_side', 'attacker'));
      if tv.owner is not null and tv.owner <> m.owner then
        perform private.report(tv.owner, case when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || ' (' || tv.x || '|' || tv.y || '). Saque: ' ||
          loot[1] || '/' || loot[2] || '/' || loot[3] || '.' || support_note,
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

revoke all on function public.march(bigint,int,int,text,jsonb) from public, anon;
grant execute on function public.march(bigint,int,int,text,jsonb) to authenticated;
