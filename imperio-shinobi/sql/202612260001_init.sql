-- Império Shinobi — backend Supabase (mundo fechado, 6 amigos)
-- Autoridade: cliente NÃO escreve nas tabelas. Só chama RPCs security definer
-- que validam auth.uid(), posse, recursos, requisitos e relógio do servidor.
-- Espelha o servidor mínimo Node/SQLite (regras mínimas; fórmulas completas
-- do protótipo entram depois no mesmo desenho transacional).

create extension if not exists pgcrypto;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table if not exists private.game_config (
  id int primary key check (id = 1),
  owner_invite_hash text,
  world_speed numeric not null default 1,
  timezone text not null default 'America/Belem'
);
insert into private.game_config (id) values (1) on conflict (id) do nothing;

create table if not exists private.players (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text not null unique check (char_length(name) between 2 and 24),
  created_at timestamptz not null default now()
);
create table if not exists private.villages (
  id bigint generated always as identity primary key,
  owner uuid references private.players(user_id) on delete set null,
  name text not null,
  x int not null check (x between 450 and 549),
  y int not null check (y between 450 and 549),
  data jsonb not null,
  unique (x, y)
);
create table if not exists private.invites (
  code_hash text primary key,
  from_user uuid not null references private.players(user_id),
  x int not null, y int not null,
  expires_at timestamptz not null,
  used_by uuid references private.players(user_id)
);
create table if not exists private.marches (
  id bigint generated always as identity primary key,
  owner uuid not null references private.players(user_id),
  from_v bigint not null references private.villages(id),
  to_v bigint not null references private.villages(id),
  kind text not null check (kind in ('attack','support','return')),
  troops jsonb not null,
  loot jsonb not null default '[0,0,0]'::jsonb,
  depart_ms bigint not null,
  arrive_ms bigint not null,
  done boolean not null default false
);
create index if not exists marches_due_idx on private.marches (arrive_ms) where not done;
create table if not exists private.reports (
  id bigint generated always as identity primary key,
  account uuid not null references private.players(user_id),
  at_ms bigint not null,
  title text not null,
  body text not null,
  read boolean not null default false
);
create table if not exists private.audit_log (
  id bigint generated always as identity primary key,
  account uuid,
  at_ms bigint not null,
  action text not null,
  detail jsonb not null default '{}'::jsonb
);

-- Sem policies de escrita/leitura direta: RLS ligado + revoke = cliente só RPC.
alter table private.game_config enable row level security;
alter table private.players enable row level security;
alter table private.villages enable row level security;
alter table private.invites enable row level security;
alter table private.marches enable row level security;
alter table private.reports enable row level security;
alter table private.audit_log enable row level security;
revoke all on all tables in schema private from public, anon, authenticated;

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
create or replace function private.process_due_events() returns int
language plpgsql security definer set search_path = private, public as $$
declare m record; fv record; tv record; troops jsonb; k text;
  atk numeric; def numeric; win boolean; ratio numeric;
  atk_loss numeric; def_loss numeric; survivors jsonb; loot_cap numeric;
  loot numeric[]; total numeric; dist numeric; spd numeric; n int := 0;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  for m in select * from private.marches
            where not done and arrive_ms <= private.now_ms()
            order by arrive_ms, id for update skip locked loop
    update private.marches set done = true where id = m.id;
    select * into fv from private.villages where id = m.from_v for update;
    select * into tv from private.villages where id = m.to_v for update;
    fv.data := private.tick_data(fv.data); tv.data := private.tick_data(tv.data);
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
    elsif m.kind = 'support' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      perform private.report(tv.owner, 'Apoio chegou', 'Reforços chegaram a ' || tv.name || '.');
    else
      atk := 0; def := 20 + 50 * (tv.data->'b'->>'wall')::int;
      for k in select jsonb_object_keys(troops) loop
        atk := atk + (private.units()->k->>'atk')::numeric * (troops->>k)::int; end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        def := def + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int; end loop;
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
      perform private.report(m.owner, case when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '.');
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

-- ---------- RPCs públicas (única porta do cliente) ----------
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
  code := encode(gen_random_bytes(6), 'hex');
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
    'marches', coalesce((select jsonb_agg(to_jsonb(mm) order by mm.arrive_ms)
      from private.marches mm where mm.owner = uid and not mm.done), '[]'::jsonb),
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

create or replace function public.march(p_village bigint, p_x int, p_y int,
  p_kind text, p_troops jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target_id bigint; target_owner uuid;
  k text; dist numeric; spd numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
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
  return jsonb_build_object('ok', true, 'march', mid, 'arrive', arrive, 'distance', dist);
end $$;

create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner into r
        from private.villages v left join private.players p on p.user_id = v.owner
       where v.x = xx and v.y = yy;
      if found then out := out || jsonb_build_array(to_jsonb(r));
      elsif private.seeded_abandoned(xx,yy) then
        out := out || jsonb_build_array(jsonb_build_object(
          'x',xx,'y',yy,'name','Aldeia abandonada','owner',null));
      end if;
    end loop;
  end loop;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out);
end $$;

revoke all on function public.register_with_invite(text,text),
  public.create_invite(), public.get_state(), public.build(bigint,text),
  public.train(bigint,text,int), public.march(bigint,int,int,text,jsonb),
  public.map_around(int,int) from public, anon;
grant execute on function public.register_with_invite(text,text),
  public.create_invite(), public.get_state(), public.build(bigint,text),
  public.train(bigint,text,int), public.march(bigint,int,int,text,jsonb),
  public.map_around(int,int) to authenticated;
