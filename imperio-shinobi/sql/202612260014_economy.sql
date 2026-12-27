-- Império Shinobi — migration 014: PACOTE MUNDO/ECONOMIA
-- Mercado de jogadores (comerciantes), aldeias bônus ⭐, demolir edifício,
-- renomear aldeia. Dia/noite é visual do cliente (bônus noturno já é 013).
-- NÃO executar sem aprovação do João. Executar em blocos exatos enviados
-- pelo agente principal + inventário/API/jogo real, só depois publicar o
-- cliente (publicar antes quebra Mercado/demolir/renomear).
--
-- Regras:
-- * Mercado: max 25, req Torre 3 + Armazém 2, custo 100/80/40, t25, pop 5.
--   Comerciantes = nível do Mercado, capacidade 1.000/comerciante,
--   velocidade 6 min/campo. Oferta: dou X do recurso A por Y do B, raio
--   opcional (campos), dura 24h; recursos do ofertante ficam em custódia
--   (saem do armazém ao criar; cancelamento/expiração devolve, teto do
--   armazém). Aceitar debita o pagamento do comprador e os comerciantes
--   dos dois lados viajam ao mesmo tempo (marchas kind 'return' com
--   meta.trade e carga no loot: o motor atual entrega no destino com teto
--   do armazém; excedente se perde). Comerciante libera ao entregar
--   (simplificação: sem perna de volta vazia ocupando o comerciante).
-- * Troca NPC 2:1 (dou 2, recebo 1) instantânea, só Mercado 10+, sem
--   comerciante (o mercador NPC vem até a aldeia). Documentado no cliente.
-- * Aldeia bônus ⭐: ~4% das abandonadas semeadas (hash determinístico):
--   +30% madeira OU argila OU ferro, ou +10% em tudo. Bônus fica gravado
--   em data.bonus e NÃO se perde ao conquistar. Produção aplica no
--   tick_data. Estrela no mapa, texto no campo selecionado, no relatório
--   de batalha e no de espionagem.
-- * Demolir: Torre 15+, um nível por vez na fila de construção
--   (buildQ com demolish=true), tempo = metade do tempo de construir
--   aquele nível, sem devolução de recursos. Torre não desce abaixo de
--   1; edifício com item na fila não pode ser demolido.
-- * Renomear aldeia: 3–40 caracteres.

-- ===== edifícios: base 013 + Mercado =====
create or replace function private.buildings() returns jsonb language sql immutable as $$
  select '{"main":{"max":30,"cost":[90,80,70],"t":25,"pop":5},
           "barracks":{"max":25,"cost":[200,170,90],"t":30,"pop":7,"req":{"main":3}},
           "wood":{"max":30,"cost":[50,60,40],"t":15,"pop":5},
           "clay":{"max":30,"cost":[65,50,40],"t":15,"pop":5},
           "iron":{"max":30,"cost":[75,65,70],"t":18,"pop":6},
           "farm":{"max":30,"cost":[45,40,30],"t":15,"pop":0},
           "warehouse":{"max":30,"cost":[60,50,40],"t":16,"pop":0},
           "wall":{"max":20,"cost":[50,100,20],"t":25,"pop":5,"req":{"barracks":1}},
           "monument":{"max":5,"cost":[300,250,200],"t":45,"pop":10,"req":{"main":5}},
           "academia":{"max":20,"cost":[220,160,90],"t":40,"pop":8,"req":{"main":15,"barracks":10}},"hideout":{"max":10,"cost":[80,60,40],"t":20,"pop":2,"req":{"main":1}},
           "market":{"max":25,"cost":[100,80,40],"t":25,"pop":5,"req":{"main":3,"warehouse":2}}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0,"academia":0,"hideout":0,"market":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0,"jonin_tai":0,"jonin_nin":0,"jonin_gen":0,"anbu":0,"sannin":0,"emissario":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100, 'element', 'fogo') $$;

create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market')
      and e.value ~ '^-?[0-9]+$'), 0) $$;
revoke all on function private.village_points(jsonb) from public, anon, authenticated;

-- ===== aldeias bônus ⭐ =====
-- ~4% das abandonadas semeadas: hash(seed 14) % 25 = 0. Tipo pelo mesmo hash.
create or replace function private.bonus_kind(px int, py int) returns text
language sql immutable as $$
  select case
    when not private.seeded_abandoned(px, py) then null
    when abs(hashtextextended(px::text || ':' || py::text, 14)) % 25 <> 0 then null
    else (array['wood','clay','iron','all'])
      [1 + (abs(hashtextextended(px::text || ':' || py::text, 15)) % 4)]
  end $$;
create or replace function private.bonus_factor(d jsonb, res_i int)
returns numeric language sql immutable as $$
  select case
    when d->>'bonus' = 'all' then 1.10
    when d->>'bonus' = (array['wood','clay','iron'])[res_i] then 1.30
    else 1.0 end $$;
create or replace function private.bonus_label(kind text) returns text
language sql immutable as $$
  select case kind
    when 'wood' then '⭐ +30% produção de madeira'
    when 'clay' then '⭐ +30% produção de argila'
    when 'iron' then '⭐ +30% produção de ferro'
    when 'all'  then '⭐ +10% produção de todos os recursos'
    else null end $$;
revoke all on function private.bonus_kind(int,int),
  private.bonus_factor(jsonb,int), private.bonus_label(text)
  from public, anon, authenticated;

-- ===== tick_data: base 012 + bônus de produção + demolição na fila =====
create or replace function private.tick_data(d jsonb) returns jsonb
language plpgsql as $$
declare
  t bigint := private.now_ms();
  dt numeric := greatest(0, (t - (d->>'updated')::bigint) / 1000.0);
  speed numeric := (select world_speed from private.game_config where id = 1);
  res numeric[] := array[(d->'res'->>0)::numeric,(d->'res'->>1)::numeric,(d->'res'->>2)::numeric];
  keys text[] := array['wood','clay','iron'];
  q jsonb; newq jsonb; i int; left_n int; next_ms bigint;
  loyalty_now numeric;
begin
  for i in 1..3 loop
    res[i] := least(private.cap((d->'b'->>'warehouse')::int),
      res[i] + private.prod((d->'b'->>keys[i])::int)
        * private.bonus_factor(d, i) * speed * dt / 3600);
  end loop;
  d := jsonb_set(d, '{res}', to_jsonb(res));
  d := jsonb_set(d, '{updated}', to_jsonb(t));
  -- lealdade regenera +1/hora (× velocidade do mundo) até 100; fração
  -- guardada no jsonb p/ não perder o resto entre ticks curtos
  loyalty_now := least(100, coalesce((d->>'loyalty')::numeric,100)
    + speed * dt / 3600);
  d := jsonb_set(d, '{loyalty}', to_jsonb(loyalty_now));
  -- fila sequencial: completa em ordem todos os itens já vencidos
  while jsonb_array_length(d->'buildQ') > 0
        and ((d->'buildQ'->0)->>'end')::bigint <= t loop
    q := d->'buildQ'->0;
    -- item normal sobe 1 nível; demolição (014) desce 1, piso 0
    d := jsonb_set(d, array['b', q->>'b'],
      to_jsonb(greatest(0, coalesce((d->'b'->>(q->>'b'))::int,0)
        + case when coalesce((q->>'demolish')::boolean,false) then -1 else 1 end)));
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

-- ===== pop_used: base 008, demolição na fila não ocupa população =====
create or replace function private.pop_used(p_village bigint, d jsonb) returns int
language plpgsql stable as $$
declare total int := 0; k text; q jsonb; m record;
begin
  for k in select jsonb_object_keys(private.buildings()) loop
    total := total + coalesce((private.buildings()->k->>'pop')::int,0)
      * coalesce((d->'b'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'buildQ','[]'::jsonb)) loop
    if not coalesce((q->>'demolish')::boolean,false) then
      total := total + coalesce((private.buildings()->(q->>'b')->>'pop')::int,0);
    end if;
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

-- ===== ensure_abandoned: base 013 + bônus ⭐ gravado + market 0 =====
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
  d := jsonb_set(d, '{troops}', jsonb_build_object('genin', genin_n, 'chunin', 0, 'jonin_tai', 0, 'jonin_nin', 0, 'jonin_gen', 0, 'anbu', 0, 'sannin', 0, 'emissario', 0));
  d := jsonb_set(d, '{b}', case tier
    when 0 then jsonb_build_object('main',1,'barracks',0,'wood',1,'clay',1,'iron',1,
                  'farm',1,'warehouse',1,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0)
    when 1 then jsonb_build_object('main',3,'barracks',2,'wood',5,'clay',5,'iron',4,
                  'farm',3,'warehouse',4,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0)
    else jsonb_build_object('main',6,'barracks',4,'wood',9,'clay',9,'iron',8,
                  'farm',7,'warehouse',7,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0) end);
  d := d || jsonb_build_object('element', private.village_element('{}'::jsonb, px, py),
    'bonus', private.bonus_kind(px, py), 'abandoned', true, 'trainQ', '[]'::jsonb,
    'stationed_support', '[]'::jsonb, 'support_cooldown_until', 0);
  insert into private.villages(owner, name, x, y, data)
    values (null, 'Aldeia abandonada', px, py, d)
    on conflict (x, y) do nothing returning id into vid;
  if vid is null then select id into vid from private.villages where x = px and y = py; end if;
  return vid;
end $$;

-- ===== build: base 010, nível efetivo desconta demolições na fila =====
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
  if not (coalesce(v.data->'b','{}'::jsonb) ? p_building) then
    v.data := jsonb_set(v.data, array['b',p_building], to_jsonb(0));
  end if;
  lvl := coalesce((v.data->'b'->>p_building)::int,0)
       + (select coalesce(sum(case when coalesce((q->>'demolish')::boolean,false)
                                   then -1 else 1 end),0)
            from jsonb_array_elements(v.data->'buildQ') q where q->>'b' = p_building);
  if lvl >= (cfg->>'max')::int then raise exception 'nível máximo'; end if;
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if coalesce((v.data->'b'->>k)::int,0) < (cfg->'req'->>k)::int then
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
  dur := (cfg->>'t')::numeric * 60 * power(1.2,lvl)
       * power(1.05, -coalesce((v.data->'b'->>'main')::int,1)) / speed;
  start_ms := coalesce((select max((q->>'end')::bigint)
    from jsonb_array_elements(v.data->'buildQ') q), private.now_ms());
  v.data := jsonb_set(v.data, '{buildQ}', (v.data->'buildQ') ||
    jsonb_build_array(jsonb_build_object('b',p_building,'end',start_ms + (dur*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'ends', start_ms + (dur*1000)::bigint);
end $$;
-- ===== Mercado de jogadores =====
create table if not exists private.market_offers(
  id bigint generated always as identity primary key,
  village_id bigint not null references private.villages(id),
  owner uuid not null references private.players(user_id),
  give_res int not null check (give_res between 0 and 2),
  give_amt int not null check (give_amt > 0),
  want_res int not null check (want_res between 0 and 2),
  want_amt int not null check (want_amt > 0),
  radius int check (radius is null or radius between 1 and 100),
  merchants int not null check (merchants > 0),
  created_ms bigint not null default private.now_ms(),
  expires_ms bigint not null,
  status text not null default 'open'
    check (status in ('open','accepted','cancelled','expired')),
  accepted_by uuid references private.players(user_id),
  accepted_village bigint references private.villages(id));
create index if not exists market_offers_open_idx
  on private.market_offers (status, expires_ms);
alter table private.market_offers enable row level security;
revoke all on private.market_offers from public, anon, authenticated;

-- comerciantes ocupados: ofertas abertas da aldeia + caravanas a caminho
-- que saíram dela (meta.trade, home_v = aldeia de origem)
create or replace function private.merchants_used(p_village bigint)
returns int language sql stable as $$
  select coalesce((select sum(merchants) from private.market_offers
                    where village_id = p_village and status = 'open'),0)::int
       + coalesce((select sum(coalesce((meta->>'merchants')::int,0))
                     from private.marches
                    where kind = 'return' and not done
                      and coalesce((meta->>'trade')::boolean,false)
                      and (meta->>'home_v')::bigint = p_village),0)::int $$;
revoke all on function private.merchants_used(bigint)
  from public, anon, authenticated;

-- expira ofertas vencidas e devolve a custódia (teto do armazém).
-- Chamado nas RPCs de mercado, get_state e process_due_events (cron).
create or replace function private.market_tick() returns int
language plpgsql security definer set search_path = private, public as $$
declare o record; v record; n int := 0;
begin
  for o in select * from private.market_offers
            where status = 'open' and expires_ms <= private.now_ms()
            for update skip locked loop
    update private.market_offers set status = 'expired' where id = o.id;
    select * into v from private.villages where id = o.village_id for update;
    if found then
      v.data := private.tick_data(v.data);
      v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
        least(private.cap((v.data->'b'->>'warehouse')::int),
          (v.data->'res'->>0)::numeric
            + case when o.give_res = 0 then o.give_amt else 0 end),
        least(private.cap((v.data->'b'->>'warehouse')::int),
          (v.data->'res'->>1)::numeric
            + case when o.give_res = 1 then o.give_amt else 0 end),
        least(private.cap((v.data->'b'->>'warehouse')::int),
          (v.data->'res'->>2)::numeric
            + case when o.give_res = 2 then o.give_amt else 0 end)]));
      update private.villages set data = v.data where id = v.id;
    end if;
    perform private.notify(o.owner, 'market', '🧺 Oferta do Mercado expirou',
      'Sua oferta de ' || o.give_amt || ' de '
      || (array['madeira','argila','ferro'])[o.give_res+1]
      || ' expirou sem comprador; os recursos voltaram ao armazém.');
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.market_tick() from public, anon, authenticated;

create or replace function public.market_list(p_village bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; lvl int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid;
  if not found then raise exception 'aldeia inválida'; end if;
  lvl := coalesce((v.data->'b'->>'market')::int,0);
  return jsonb_build_object(
    'market_level', lvl,
    'merchants_total', lvl,
    'merchants_used', private.merchants_used(v.id),
    'merchants_free', greatest(0, lvl - private.merchants_used(v.id)),
    'capacity_each', 1000, 'speed_min_field', 6,
    'offers', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'mine', o.owner = uid,
        'seller', p.name, 'village', sv.name, 'x', sv.x, 'y', sv.y,
        'dist', round(sqrt(power(sv.x-v.x,2)+power(sv.y-v.y,2))::numeric,1),
        'give_res', o.give_res, 'give_amt', o.give_amt,
        'want_res', o.want_res, 'want_amt', o.want_amt,
        'radius', o.radius, 'expires_ms', o.expires_ms,
        'in_radius', o.radius is null
          or sqrt(power(sv.x-v.x,2)+power(sv.y-v.y,2)) <= o.radius)
        order by o.created_ms desc)
      from private.market_offers o
      join private.villages sv on sv.id = o.village_id
      join private.players p on p.user_id = o.owner
     where o.status = 'open' and o.expires_ms > private.now_ms()
       and (o.owner = uid or o.radius is null
            or sqrt(power(sv.x-v.x,2)+power(sv.y-v.y,2)) <= o.radius)),
      '[]'::jsonb));
end $$;

create or replace function public.market_create(p_village bigint,
  p_give_res int, p_give_amt int, p_want_res int, p_want_amt int,
  p_radius int default null)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; lvl int; need int; oid bigint;
begin
  perform private.process_due_events();
  if p_give_res not between 0 and 2 or p_want_res not between 0 and 2
     or p_give_res = p_want_res then
    raise exception 'escolha dois recursos diferentes'; end if;
  if p_give_amt < 100 or p_want_amt < 100 then
    raise exception 'oferta mínima: 100 de cada lado'; end if;
  if p_radius is not null and p_radius not between 1 and 100 then
    raise exception 'raio inválido (1–100 campos ou vazio = mundo todo)'; end if;
  select * into v from private.villages where id = p_village and owner = uid
    for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  lvl := coalesce((v.data->'b'->>'market')::int,0);
  if lvl < 1 then raise exception 'construa o Mercado primeiro (Torre 3 + Armazém 2)'; end if;
  need := ceil(p_give_amt / 1000.0)::int;
  if need > lvl - private.merchants_used(v.id) then
    raise exception 'comerciantes livres insuficientes: precisa %, tem %',
      need, greatest(0, lvl - private.merchants_used(v.id)); end if;
  if (v.data->'res'->>p_give_res)::numeric < p_give_amt then
    raise exception 'recursos insuficientes para a oferta'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric - case when p_give_res=0 then p_give_amt else 0 end,
    (v.data->'res'->>1)::numeric - case when p_give_res=1 then p_give_amt else 0 end,
    (v.data->'res'->>2)::numeric - case when p_give_res=2 then p_give_amt else 0 end]));
  update private.villages set data = v.data where id = v.id;
  insert into private.market_offers(village_id, owner, give_res, give_amt,
    want_res, want_amt, radius, merchants, expires_ms)
  values (v.id, uid, p_give_res, p_give_amt, p_want_res, p_want_amt,
    p_radius, need, private.now_ms() + 24*3600*1000)
  returning id into oid;
  return jsonb_build_object('ok', true, 'offer_id', oid, 'merchants', need);
end $$;

create or replace function public.market_cancel(p_offer bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); o record; v record;
begin
  perform private.process_due_events();
  select * into o from private.market_offers
   where id = p_offer and owner = uid and status = 'open' for update;
  if not found then raise exception 'oferta não encontrada ou já fechada'; end if;
  update private.market_offers set status = 'cancelled' where id = o.id;
  select * into v from private.villages where id = o.village_id for update;
  v.data := private.tick_data(v.data);
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>0)::numeric + case when o.give_res=0 then o.give_amt else 0 end),
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>1)::numeric + case when o.give_res=1 then o.give_amt else 0 end),
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>2)::numeric + case when o.give_res=2 then o.give_amt else 0 end)]));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.market_accept(p_offer bigint,
  p_village bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); o record; buyer record; seller record;
  lvl int; need int; dist numeric; arrive bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  cargo_give jsonb; cargo_want jsonb; seller_name text; buyer_name text;
begin
  perform private.process_due_events();
  select * into o from private.market_offers
   where id = p_offer and status = 'open'
     and expires_ms > private.now_ms() for update;
  if not found then raise exception 'oferta não encontrada, expirada ou já aceita'; end if;
  if o.owner = uid then raise exception 'não compre a própria oferta'; end if;
  select * into buyer from private.villages
   where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  select * into seller from private.villages where id = o.village_id;
  dist := sqrt(power(seller.x-buyer.x,2)+power(seller.y-buyer.y,2));
  if o.radius is not null and dist > o.radius then
    raise exception 'sua aldeia está fora do raio da oferta (% campos)', o.radius;
  end if;
  buyer.data := private.tick_data(buyer.data);
  lvl := coalesce((buyer.data->'b'->>'market')::int,0);
  if lvl < 1 then raise exception 'construa o Mercado primeiro (Torre 3 + Armazém 2)'; end if;
  need := ceil(o.want_amt / 1000.0)::int;
  if need > lvl - private.merchants_used(buyer.id) then
    raise exception 'comerciantes livres insuficientes: precisa %, tem %',
      need, greatest(0, lvl - private.merchants_used(buyer.id)); end if;
  if (buyer.data->'res'->>o.want_res)::numeric < o.want_amt then
    raise exception 'recursos insuficientes para pagar a oferta'; end if;
  buyer.data := jsonb_set(buyer.data, '{res}', to_jsonb(array[
    (buyer.data->'res'->>0)::numeric - case when o.want_res=0 then o.want_amt else 0 end,
    (buyer.data->'res'->>1)::numeric - case when o.want_res=1 then o.want_amt else 0 end,
    (buyer.data->'res'->>2)::numeric - case when o.want_res=2 then o.want_amt else 0 end]));
  update private.villages set data = buyer.data where id = buyer.id;
  update private.market_offers
     set status = 'accepted', accepted_by = uid, accepted_village = buyer.id
   where id = o.id;
  arrive := private.now_ms() + (dist * 6 * 60000 / speed)::bigint;
  cargo_give := to_jsonb(array[
    case when o.give_res=0 then o.give_amt else 0 end,
    case when o.give_res=1 then o.give_amt else 0 end,
    case when o.give_res=2 then o.give_amt else 0 end]);
  cargo_want := to_jsonb(array[
    case when o.want_res=0 then o.want_amt else 0 end,
    case when o.want_res=1 then o.want_amt else 0 end,
    case when o.want_res=2 then o.want_amt else 0 end]);
  -- caravana do vendedor leva a mercadoria; a do comprador leva o pagamento.
  -- kind 'return' + loot = entrega no destino pelo motor atual (teto armazém).
  insert into private.marches(owner, from_v, to_v, kind, troops, loot,
    depart_ms, arrive_ms, meta)
  values (o.owner, seller.id, buyer.id, 'return', '{}'::jsonb, cargo_give,
    private.now_ms(), arrive,
    jsonb_build_object('trade', true, 'offer_id', o.id,
      'merchants', o.merchants, 'home_v', seller.id, 'cargo', cargo_give));
  insert into private.marches(owner, from_v, to_v, kind, troops, loot,
    depart_ms, arrive_ms, meta)
  values (uid, buyer.id, seller.id, 'return', '{}'::jsonb, cargo_want,
    private.now_ms(), arrive,
    jsonb_build_object('trade', true, 'offer_id', o.id,
      'merchants', need, 'home_v', buyer.id, 'cargo', cargo_want));
  select name into seller_name from private.players where user_id = o.owner;
  select name into buyer_name from private.players where user_id = uid;
  perform private.notify(o.owner, 'market', '🧺 Oferta aceita no Mercado',
    buyer_name || ' (' || buyer.name || ' ' || buyer.x || '|' || buyer.y
    || ') aceitou sua oferta. Caravanas a caminho, entrega em '
    || to_char(to_timestamp(arrive/1000.0) at time zone 'America/Belem',
               'DD/MM HH24:MI') || '.');
  perform private.notify(uid, 'market', '🧺 Compra fechada no Mercado',
    'Você comprou de ' || seller_name || ' (' || seller.name || '). '
    || 'Caravanas a caminho, entrega em '
    || to_char(to_timestamp(arrive/1000.0) at time zone 'America/Belem',
               'DD/MM HH24:MI') || '.');
  return jsonb_build_object('ok', true, 'arrive_ms', arrive,
    'dist', round(dist,1), 'merchants', need);
end $$;

-- troca NPC 2:1 instantânea, Mercado 10+ (sem comerciante)
create or replace function public.npc_trade(p_village bigint,
  p_give_res int, p_give_amt int, p_want_res int)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; lvl int; got int;
begin
  perform private.process_due_events();
  if p_give_res not between 0 and 2 or p_want_res not between 0 and 2
     or p_give_res = p_want_res then
    raise exception 'escolha dois recursos diferentes'; end if;
  if p_give_amt < 100 then raise exception 'troca mínima: 100'; end if;
  select * into v from private.villages where id = p_village and owner = uid
    for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  lvl := coalesce((v.data->'b'->>'market')::int,0);
  if lvl < 10 then
    raise exception 'mercador NPC só atende Mercado nível 10+ (seu: %)', lvl;
  end if;
  if (v.data->'res'->>p_give_res)::numeric < p_give_amt then
    raise exception 'recursos insuficientes'; end if;
  got := floor(p_give_amt / 2.0)::int;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>0)::numeric
        - case when p_give_res=0 then p_give_amt else 0 end
        + case when p_want_res=0 then got else 0 end),
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>1)::numeric
        - case when p_give_res=1 then p_give_amt else 0 end
        + case when p_want_res=1 then got else 0 end),
    least(private.cap((v.data->'b'->>'warehouse')::int),
      (v.data->'res'->>2)::numeric
        - case when p_give_res=2 then p_give_amt else 0 end
        + case when p_want_res=2 then got else 0 end)]));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'received', got);
end $$;

-- ===== demolir edifício (Torre 15+) =====
create or replace function public.demolish(p_village bigint, p_building text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; cfg jsonb := private.buildings()->p_building;
  lvl int; dur numeric; start_ms bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid
    for update;
  if not found or cfg is null then raise exception 'aldeia/edifício inválido'; end if;
  v.data := private.tick_data(v.data);
  if coalesce((v.data->'b'->>'main')::int,0) < 15 then
    raise exception 'demolir exige Torre do Hokage nível 15+'; end if;
  lvl := coalesce((v.data->'b'->>p_building)::int,0);
  if lvl <= (case when p_building = 'main' then 1 else 0 end) then
    raise exception 'nada para demolir neste edifício'; end if;
  if exists (select 1 from jsonb_array_elements(v.data->'buildQ') q
              where q->>'b' = p_building) then
    raise exception 'edifício com obra na fila — espere terminar'; end if;
  -- metade do tempo de construir o nível atual; sem devolução
  dur := (cfg->>'t')::numeric * 60 * power(1.2, lvl - 1)
       * power(1.05, -coalesce((v.data->'b'->>'main')::int,1)) / speed / 2;
  start_ms := coalesce((select max((q->>'end')::bigint)
    from jsonb_array_elements(v.data->'buildQ') q), private.now_ms());
  v.data := jsonb_set(v.data, '{buildQ}', (v.data->'buildQ') ||
    jsonb_build_array(jsonb_build_object('b', p_building, 'demolish', true,
      'end', start_ms + (dur*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true,
    'ends', start_ms + (dur*1000)::bigint, 'to_level', lvl - 1);
end $$;

-- ===== renomear aldeia =====
create or replace function public.rename_village(p_village bigint, p_name text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); clean text := btrim(coalesce(p_name,''));
begin
  if char_length(clean) not between 3 and 40
     or clean ~ '[[:cntrl:]]' then
    raise exception 'nome da aldeia: 3 a 40 caracteres'; end if;
  update private.villages set name = clean
   where id = p_village and owner = uid;
  if not found then raise exception 'aldeia inválida'; end if;
  return jsonb_build_object('ok', true, 'name', clean);
end $$;
-- ===== process_due_events: base 013 + expiração do Mercado no cron
-- + bônus ⭐ no relatório de batalha e no de espionagem =====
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
  atk_leader private.leaders%rowtype; def_leader private.leaders%rowtype;
  atk_leader_fell boolean; def_leader_fell boolean; atk_leader_back boolean;
  atk_xp_gain int; def_xp_gain int; leader_note text;
  atk_total_n int; atk_surv_n int; def_surv_n int; fall_p numeric;
  -- conquista (012)
  old_owner uuid; emissary_n int; emissary_surv int;
  loyalty_before int; loyalty_drop int; loyalty_after int;
  conquered boolean; loyalty_note text; home_v2 bigint; sup record;
  battle_survivors jsonb;
  -- combate 013: frentes tai/nin/gen, elemento, noite, esconderijo, ao vivo
  a_f numeric[]; d_raw numeric[]; d_f numeric[]; share_f numeric[];
  alf numeric[]; dlf numeric[]; fi int; unit_loss numeric; wsum numeric;
  atk_elem text; def_elem text; elem_f numeric; night boolean;
  hide_prot numeric; lootable numeric[]; combat_note text; fronts_json jsonb;
  live_atk_mult numeric[]; live_def_mult numeric; live_note text;
  live_orders_json jsonb; has_focus boolean; has_tecnica boolean;
  has_barreira boolean; has_emboscada boolean; has_evacuar boolean;
  retreat boolean; ord record; mult_w numeric; sannin_from text;
begin
  perform private.market_tick();
  perform private.leader_tick();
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
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'home', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
      end if;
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
          intel := tv.name || ' (' || tv.x || '|' || tv.y || ')'
            || coalesce(' ' || private.bonus_label(tv.data->>'bonus'), '')
            || ' — Tropas em casa: ' || (tv.data->'troops')::text;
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
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'supporting', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
        perform private.report(tv.owner, 'Apoio chegou',
          'Reforços chegaram a ' || tv.name || ' com o HOKAGE '
          || coalesce((select name || ' (' || private.leader_title(ordinal) || ')'
                         from private.leaders where owner = m.owner and alive), '')
          || ' apoiando a aldeia.');
        if tv.owner is distinct from m.owner then
          perform private.report(m.owner, 'HOKAGE em apoio',
            'Seu HOKAGE chegou a ' || tv.name || ' (' || tv.x || '|' || tv.y
            || ') e está apoiando a aldeia. Use leader_recall para chamá-lo de volta.');
        end if;
      else
        perform private.report(tv.owner, 'Apoio chegou', 'Reforços chegaram a ' || tv.name || '.');
      end if;
    else
      stationed := coalesce(tv.data->'stationed_support','[]'::jsonb);
      support_total := coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
        from jsonb_array_elements(stationed) s),0);
      support_homes := jsonb_array_length(stationed);
      own_total := coalesce((select sum(value::int) from jsonb_each_text(tv.data->'troops')),0);
      atk_leader := null; def_leader := null;
      atk_leader_fell := false; def_leader_fell := false; atk_leader_back := false;
      atk_xp_gain := 0; def_xp_gain := 0; leader_note := '';
      old_owner := tv.owner; conquered := false; loyalty_note := '';
      loyalty_before := null; loyalty_drop := null; loyalty_after := null;
      emissary_n := coalesce((troops->>'emissario')::int,0); emissary_surv := 0;
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        select * into atk_leader from private.leaders
         where owner = m.owner and alive and status = 'marching' for update;
      end if;
      -- defende o HOKAGE vivo de maior nível presente na aldeia alvo
      -- (em casa ou apoiando), desde que não seja o do atacante
      select * into def_leader from private.leaders
       where alive and status in ('home','supporting') and at_v = tv.id
         and owner is distinct from m.owner
       order by level desc, ordinal limit 1 for update;
      -- ===== COMBATE 3 FRENTES (013) =====
      -- Atacante luta na frente da especialidade (Genin/Chunin taijutsu,
      -- Jonin a sua, Sannin/Emissário/ANBU dividem pelas 3). Defensor
      -- defende todas: plena na própria, Jonin 40% fora, Genin/Chunin
      -- 30% fora do taijutsu, Sannin/Emissário 100%, ANBU 40%.
      -- Defesa dividida proporcional à composição do ataque (fóruns):
      -- D_f = share_f * D_raw_f; perdas por frente (perd/venc)^1.5.
      a_f := array[0,0,0]::numeric[]; d_raw := array[0,0,0]::numeric[];
      d_f := array[0,0,0]::numeric[]; share_f := array[0,0,0]::numeric[];
      alf := array[0,0,0]::numeric[]; dlf := array[0,0,0]::numeric[];
      for k in select jsonb_object_keys(troops) loop
        fi := private.unit_front(k);
        if fi = 0 then
          for i in 1..3 loop
            a_f[i] := a_f[i] + coalesce((private.units()->k->>'atk')::numeric,0)
              * (troops->>k)::int / 3.0;
          end loop;
        else
          a_f[fi] := a_f[fi] + coalesce((private.units()->k->>'atk')::numeric,0)
            * (troops->>k)::int;
        end if;
      end loop;
      if atk_leader.owner is not null then
        for i in 1..3 loop
          a_f[i] := a_f[i] * (1 + private.leader_buff(atk_leader, 'attack'))
            + private.leader_power(atk_leader, 'attack') * case
                when atk_leader.specialty in ('barreira','invocacao') then 0.7
                when (atk_leader.specialty = 'taijutsu' and i = 1)
                  or (atk_leader.specialty = 'ninjutsu' and i = 2)
                  or (atk_leader.specialty = 'genjutsu' and i = 3) then 1.0
                else 0.4 end;
        end loop;
      end if;
      for i in 1..3 loop
        d_raw[i] := 20 + 50 * coalesce((tv.data->'b'->>'wall')::int,0);
      end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        for i in 1..3 loop
          d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10)
            * (tv.data->'troops'->>k)::int * private.def_factor(k, i);
        end loop;
      end loop;
      for i in 1..3 loop
        d_raw[i] := d_raw[i] + 25 * support_total * private.def_factor('genin', i);
      end loop;
      if def_leader.owner is not null then
        for i in 1..3 loop
          d_raw[i] := d_raw[i] * (1 + private.leader_buff(def_leader, 'defense'))
            + private.leader_power(def_leader, 'defense') * case
                when def_leader.specialty in ('barreira','invocacao') then 0.7
                when (def_leader.specialty = 'taijutsu' and i = 1)
                  or (def_leader.specialty = 'ninjutsu' and i = 2)
                  or (def_leader.specialty = 'genjutsu' and i = 3) then 1.0
                else 0.4 end;
        end loop;
      end if;
      -- elemento da aldeia: ciclo fogo>vento>raio>terra>água>fogo, ±5%
      atk_elem := private.village_element(fv.data, fv.x, fv.y);
      def_elem := private.village_element(tv.data, tv.x, tv.y);
      elem_f := private.element_factor(atk_elem, def_elem);
      if elem_f < 1 and coalesce((troops->>'sannin')::int,0) > 0 then
        elem_f := 1; -- Sannin tem todos os elementos: ignora desvantagem
      end if;
      -- bônus noturno: chegada 00:00-08:00 (America/Belem), defesa +100%,
      -- só aldeia de jogador (abandonada não, espionagem não passa aqui)
      night := tv.owner is not null
        and extract(hour from to_timestamp(m.arrive_ms/1000.0)
                    at time zone 'America/Belem') < 8;
      -- ordens ao vivo (só jogador x jogador; offline = postura padrão)
      live_atk_mult := array[1,1,1]::numeric[]; live_def_mult := 1;
      has_focus := false; has_tecnica := false; has_barreira := false;
      has_emboscada := false; has_evacuar := false; retreat := false;
      live_note := ''; live_orders_json := '[]'::jsonb;
      for ord in select * from private.live_orders
                  where march_id = m.id order by side, phase loop
        live_orders_json := live_orders_json || jsonb_build_array(
          jsonb_build_object('side', ord.side, 'phase', ord.phase,
                             'action', ord.action));
        if ord.action = 'foco_tai' then
          live_atk_mult[1] := live_atk_mult[1] + 0.10; has_focus := true;
        elsif ord.action = 'foco_nin' then
          live_atk_mult[2] := live_atk_mult[2] + 0.10; has_focus := true;
        elsif ord.action = 'foco_gen' then
          live_atk_mult[3] := live_atk_mult[3] + 0.10; has_focus := true;
        elsif ord.action = 'tecnica' then has_tecnica := true;
        elsif ord.action = 'recuar' then retreat := true;
        elsif ord.action = 'barreira' then has_barreira := true;
        elsif ord.action = 'reforcar' then live_def_mult := live_def_mult + 0.20;
        elsif ord.action = 'emboscada' then has_emboscada := true;
        elsif ord.action = 'evacuar' then has_evacuar := true;
        end if;
      end loop;
      if has_tecnica and not has_barreira then
        live_atk_mult[2] := live_atk_mult[2] + 0.15;
      end if;
      -- teto total ±15% no poder (foco/técnica/reforço)
      atk := a_f[1] + a_f[2] + a_f[3];
      if atk > 0 then
        mult_w := (a_f[1]*live_atk_mult[1] + a_f[2]*live_atk_mult[2]
                   + a_f[3]*live_atk_mult[3]) / atk;
        if mult_w > 1.15 then
          for i in 1..3 loop
            live_atk_mult[i] := 1 + (live_atk_mult[i] - 1) * 0.15 / (mult_w - 1);
          end loop;
        end if;
      end if;
      live_def_mult := least(1.15, live_def_mult);
      for i in 1..3 loop a_f[i] := a_f[i] * live_atk_mult[i]; end loop;
      def_troops_before := tv.data->'troops';
      luck_f := 0.75 + random() * 0.5;
      if tv.owner is null or tv.owner = m.owner then morale_f := 1;
      else
        select coalesce(sum(private.village_points(vv.data)),0) into atk_pts
          from private.villages vv where vv.owner = m.owner;
        def_pts := private.village_points(tv.data);
        morale_f := least(1, greatest(0.30, 3 * def_pts / greatest(1,atk_pts) + 0.3));
      end if;
      for i in 1..3 loop
        a_f[i] := a_f[i] * luck_f * morale_f * elem_f;
        d_raw[i] := d_raw[i] * power(1.037, coalesce((tv.data->'b'->>'wall')::int,0))
          * live_def_mult * case when night then 2 else 1 end;
      end loop;
      atk := a_f[1] + a_f[2] + a_f[3];
      for i in 1..3 loop
        share_f[i] := case when atk > 0 then a_f[i] / atk else 0 end;
        d_f[i] := share_f[i] * d_raw[i];
      end loop;
      def := d_f[1] + d_f[2] + d_f[3];
      win := atk > def and not retreat;
      for i in 1..3 loop
        if a_f[i] <= 0 then alf[i] := 0; dlf[i] := 0;
        elsif a_f[i] > d_f[i] then
          alf[i] := power(d_f[i] / a_f[i], 1.5); dlf[i] := 1;
        else
          alf[i] := 1; dlf[i] := power(a_f[i] / nullif(d_f[i],0), 1.5);
        end if;
        if has_emboscada and has_focus then
          alf[i] := least(1, alf[i] * 1.25);
        end if;
        if retreat then alf[i] := alf[i] * 0.5; dlf[i] := dlf[i] * 0.5; end if;
      end loop;
      atk_loss := share_f[1]*alf[1] + share_f[2]*alf[2] + share_f[3]*alf[3];
      def_loss := share_f[1]*dlf[1] + share_f[2]*dlf[2] + share_f[3]*dlf[3];
      survivors := '{}'::jsonb; loot_cap := 0;
      for k in select jsonb_object_keys(troops) loop
        fi := private.unit_front(k);
        unit_loss := case when fi = 0
          then (alf[1] + alf[2] + alf[3]) / 3.0 else alf[fi] end;
        survivors := jsonb_set(survivors, array[k],
          to_jsonb(floor((troops->>k)::int * (1 - unit_loss))::int));
        loot_cap := loot_cap + floor((troops->>k)::int * (1 - unit_loss))
          * coalesce((private.units()->k->>'loot')::numeric,0);
      end loop;
      if emissary_n > 0 then
        survivors := jsonb_set(survivors, '{emissario}',
          to_jsonb(case when win and atk_loss <= 0.5 then 1 else 0 end));
      end if;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        wsum := share_f[1]*private.def_factor(k,1)
              + share_f[2]*private.def_factor(k,2)
              + share_f[3]*private.def_factor(k,3);
        unit_loss := case when wsum > 0 then
          (share_f[1]*private.def_factor(k,1)*dlf[1]
           + share_f[2]*private.def_factor(k,2)*dlf[2]
           + share_f[3]*private.def_factor(k,3)*dlf[3]) / wsum
          else def_loss end;
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(floor((tv.data->'troops'->>k)::int * (1 - unit_loss))::int));
      end loop;
      support_survivors := 0;
      wsum := share_f[1]*private.def_factor('genin',1)
            + share_f[2]*private.def_factor('genin',2)
            + share_f[3]*private.def_factor('genin',3);
      unit_loss := case when wsum > 0 then
        (share_f[1]*private.def_factor('genin',1)*dlf[1]
         + share_f[2]*private.def_factor('genin',2)*dlf[2]
         + share_f[3]*private.def_factor('genin',3)*dlf[3]) / wsum
        else def_loss end;
      for entry in select value from jsonb_array_elements(stationed) loop
        surv_n := floor(coalesce((entry->'troops'->>'genin')::int,0) * (1 - unit_loss))::int;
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
      fronts_json := jsonb_build_object(
        'tai', jsonb_build_object('atk', round(a_f[1]), 'def', round(d_f[1]),
          'atk_loss', round(alf[1],3), 'def_loss', round(dlf[1],3)),
        'nin', jsonb_build_object('atk', round(a_f[2]), 'def', round(d_f[2]),
          'atk_loss', round(alf[2],3), 'def_loss', round(dlf[2],3)),
        'gen', jsonb_build_object('atk', round(a_f[3]), 'def', round(d_f[3]),
          'atk_loss', round(alf[3],3), 'def_loss', round(dlf[3],3)));
      combat_note := ' Frentes — Taijutsu ' || round(a_f[1]) || '×' || round(d_f[1])
        || ', Ninjutsu ' || round(a_f[2]) || '×' || round(d_f[2])
        || ', Genjutsu ' || round(a_f[3]) || '×' || round(d_f[3]) || '.'
        || ' Elemento ' || atk_elem || ' × ' || def_elem
        || case when elem_f > 1 then ' (vantagem +5%)'
                when elem_f < 1 then ' (desvantagem −5%)' else '' end || '.'
        || case when night then ' 🌙 Bônus noturno: defesa +100%.' else '' end
        || coalesce(' Aldeia ' || private.bonus_label(tv.data->>'bonus') || '.', '');
      if jsonb_array_length(live_orders_json) > 0 then
        live_note := ' ⚔️ Ordens ao vivo: ' || (
          select string_agg((o->>'side') || ' f' || (o->>'phase') || ' '
                            || (o->>'action'), ', ')
            from jsonb_array_elements(live_orders_json) o) || '.'
          || case when has_tecnica and has_barreira
               then ' Barreira de chakra anulou a técnica elemental.' else '' end
          || case when has_emboscada and has_focus
               then ' Emboscada pegou o foco: perdas do atacante +25%.' else '' end
          || case when has_evacuar then ' Recursos evacuados: saque −65%.' else '' end
          || case when retreat then ' Atacante recuou: sem saque/conquista, perdas pela metade.' else '' end;
      end if;
      -- HOKAGE: XP por baixas inimigas (teto 100/batalha), chance de cair
      -- proporcional à perda do próprio lado (teto 60%, velocidade reduz
      -- até 30% relativo, olho_campo -15% relativo). Morte é PERMANENTE.
      atk_total_n := (select coalesce(sum(value::int),0) from jsonb_each_text(troops));
      atk_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(survivors));
      def_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'));
      if atk_leader.owner is not null then
        atk_xp_gain := least(100, greatest(0,
          own_total + support_total - def_surv_n - support_survivors));
        atk_leader.level := private.leader_grant_xp(
          atk_leader.owner, atk_leader.ordinal, atk_xp_gain);
        atk_leader.xp := atk_leader.xp + atk_xp_gain;
        fall_p := least(0.60, 0.65 * atk_loss)
          * (1 - least(0.30, 0.03 * coalesce((atk_leader.attrs->>'velocidade')::int,0)))
          * case when atk_leader.relic = 'olho_campo' then 0.85 else 1 end;
        atk_leader_fell := random() < fall_p;
        if atk_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu atacando ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal)
            || ') caiu em batalha — morte permanente, o nome entra para a linhagem.';
        else
          atk_leader_back := true;
          update private.leaders set at_v = tv.id
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          loot_cap := loot_cap + 100; -- o próprio HOKAGE carrega saque
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal) || ') liderou o ataque, sobreviveu e ganhou '
            || atk_xp_gain || ' XP.';
        end if;
      end if;
      if def_leader.owner is not null then
        def_xp_gain := least(100, greatest(0, atk_total_n - atk_surv_n));
        def_leader.level := private.leader_grant_xp(
          def_leader.owner, def_leader.ordinal, def_xp_gain);
        def_leader.xp := def_leader.xp + def_xp_gain;
        fall_p := least(0.60, 0.65 * def_loss)
          * (1 - least(0.30, 0.03 * coalesce((def_leader.attrs->>'velocidade')::int,0)))
          * case when def_leader.relic = 'olho_campo' then 0.85 else 1 end;
        def_leader_fell := random() < fall_p;
        if def_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = def_leader.owner and ordinal = def_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal)
            || ') caiu defendendo a aldeia — morte permanente, o nome entra para a linhagem.';
        else
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal) || ') defendeu a aldeia, sobreviveu e ganhou '
            || def_xp_gain || ' XP.';
        end if;
      end if;
      loot := array[0,0,0]::numeric[];
      hide_prot := private.hideout_protect(
        coalesce((tv.data->'b'->>'hideout')::int,0));
      if win then
        lootable := array[
          greatest(0, (tv.data->'res'->>0)::numeric - hide_prot),
          greatest(0, (tv.data->'res'->>1)::numeric - hide_prot),
          greatest(0, (tv.data->'res'->>2)::numeric - hide_prot)];
        total := greatest(1, lootable[1] + lootable[2] + lootable[3]);
        for i in 1..3 loop
          loot[i] := least(lootable[i],
                            floor(loot_cap * lootable[i] / total));
          if has_evacuar then loot[i] := floor(loot[i] * 0.35); end if;
        end loop;
        if hide_prot > 0 then
          combat_note := combat_note || ' 🕳️ Esconderijo protegeu '
            || hide_prot || ' de cada recurso.';
        end if;
        tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
          (tv.data->'res'->>0)::numeric - loot[1],
          (tv.data->'res'->>1)::numeric - loot[2],
          (tv.data->'res'->>2)::numeric - loot[3]]));
      end if;
      -- ===== LEALDADE / CONQUISTA (012) =====
      -- Emissário sobrevivente em vitória derruba a lealdade 20–35
      -- (determinístico pela marcha: mesmo resultado se reprocessar);
      -- HOKAGE atacante com Cetro do Emissário: queda mínima 30.
      -- Lealdade <= 0: conquista. Emissário é consumido (fica na aldeia);
      -- tropas sobreviventes viram guarnição e NÃO voltam; saque não
      -- volta; HOKAGE atacante fica apoiando a aldeia conquistada.
      battle_survivors := survivors;
      emissary_surv := coalesce((survivors->>'emissario')::int,0);
      if win and emissary_surv > 0 and old_owner is distinct from m.owner then
        loyalty_before := floor(coalesce((tv.data->>'loyalty')::numeric,100))::int;
        loyalty_drop := 20 + (abs(hashtextextended(
          'loyalty:' || m.id::text || ':' || m.arrive_ms::text, 12)) % 16)::int;
        if atk_leader.owner is not null and atk_leader.relic = 'cetro_emissario'
           and not atk_leader_fell then
          loyalty_drop := greatest(30, loyalty_drop);
        end if;
        loyalty_after := loyalty_before - loyalty_drop;
        -- emissário consumido nos dois casos (caiu a lealdade ou conquistou)
        survivors := jsonb_set(survivors, '{emissario}', to_jsonb(0));
        if loyalty_after <= 0 then
          conquered := true;
          loyalty_after := 25;
          tv.data := jsonb_set(tv.data, '{loyalty}', to_jsonb(25));
          -- guarnição: sobreviventes ficam na aldeia conquistada
          for k in select jsonb_object_keys(survivors) loop
            if (survivors->>k)::int > 0 then
              tv.data := jsonb_set(tv.data, array['troops',k],
                to_jsonb(coalesce((tv.data->'troops'->>k)::int,0)
                         + (survivors->>k)::int));
            end if;
          end loop;
          survivors := '{}'::jsonb;
          loot := array[0,0,0]::numeric[];  -- saque não volta
          tv.data := jsonb_set(tv.data, '{trainQ}', '[]'::jsonb);
          tv.data := jsonb_set(tv.data, '{stationed_support}', '[]'::jsonb);
          -- ANBU posicionados do antigo dono a partir desta aldeia: cancela
          if old_owner is not null then
            update private.anbu_posts set active = false
             where owner = old_owner and from_v = tv.id and active;
          end if;
          -- apoios de terceiros a caminho: voltam para a origem
          for sup in select * from private.marches
                      where not done and to_v = tv.id and kind = 'support'
                        and owner is distinct from m.owner
                        and not coalesce((meta->>'abandoned_support')::boolean,false)
                      for update loop
            update private.marches set done = true where id = sup.id;
            dist := sqrt(power(tv.x - (select x from private.villages where id = sup.from_v),2)
                       + power(tv.y - (select y from private.villages where id = sup.from_v),2));
            select max((private.units()->key->>'spd')::numeric) into spd
              from jsonb_object_keys(sup.troops) as key
             where (sup.troops->>key)::int > 0;
            insert into private.marches(owner, from_v, to_v, kind, troops,
                                        depart_ms, arrive_ms, meta)
            values (sup.owner, tv.id, sup.from_v, 'return', sup.troops,
                    private.now_ms(),
                    private.now_ms() + (dist * coalesce(spd,18) * 60000 / speed)::bigint,
                    coalesce(sup.meta,'{}'::jsonb)
                      || jsonb_build_object('conquest_return', true));
            if sup.owner is not null
               and coalesce((sup.meta->>'leader')::boolean,false) then
              update private.leaders set status = 'marching'
               where owner = sup.owner and alive and status = 'marching';
            end if;
            perform private.notify(sup.owner, 'support',
              'Apoio devolvido — aldeia conquistada',
              tv.name || ' (' || tv.x || '|' || tv.y
              || ') foi conquistada; seu apoio está voltando para casa.');
          end loop;
          -- HOKAGE defensor sobrevivente: volta para casa (ou nova casa)
          if def_leader.owner is not null and not def_leader_fell then
            select id into home_v2 from private.villages
             where owner = def_leader.owner and id <> tv.id
             order by id limit 1;
            if def_leader.home_v = tv.id and home_v2 is not null then
              update private.leaders set home_v = home_v2
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
              def_leader.home_v := home_v2;
            end if;
            if def_leader.home_v <> tv.id then
              dist := sqrt(power(tv.x - (select x from private.villages where id = def_leader.home_v),2)
                         + power(tv.y - (select y from private.villages where id = def_leader.home_v),2));
              insert into private.marches(owner, from_v, to_v, kind, troops,
                                          depart_ms, arrive_ms, meta)
              values (def_leader.owner, tv.id, def_leader.home_v, 'return',
                      '{}'::jsonb, private.now_ms(),
                      private.now_ms() + (dist * 10 * 60000 / speed)::bigint,
                      jsonb_build_object('leader', true, 'conquest_return', true));
              update private.leaders set status = 'marching'
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
            else
              -- sem outra aldeia: fica apoiando a conquistada (exílio);
              -- ao refundar, o recall o traz de volta
              update private.leaders set status = 'supporting', at_v = tv.id
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
            end if;
          end if;
          -- HOKAGE atacante sobrevivente fica apoiando a conquistada
          if atk_leader.owner is not null and not atk_leader_fell then
            update private.leaders set status = 'supporting', at_v = tv.id
             where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
            atk_leader_back := false;
          end if;
          loyalty_note := ' 🏯 CONQUISTA! Lealdade ' || loyalty_before
            || ' → 0 (queda de ' || loyalty_drop
            || '): ' || tv.name || ' agora é sua, lealdade 25. '
            || 'Tropas sobreviventes ficaram de guarnição; o Emissário ficou na aldeia.';
        else
          tv.data := jsonb_set(tv.data, '{loyalty}', to_jsonb(loyalty_after));
          loyalty_note := ' 🏯 Emissário derrubou a lealdade: '
            || loyalty_before || ' → ' || loyalty_after
            || ' (−' || loyalty_drop || ').';
        end if;
      elsif emissary_n > 0 and not win then
        loyalty_note := ' 🏯 O Emissário morreu na batalha.';
      elsif emissary_n > 0 and win and emissary_surv = 0 then
        loyalty_note := ' 🏯 Vitória, mas o Emissário morreu — lealdade intacta.';
      end if;
      -- Sannin: Jonin veterano, 2% por batalha vencida c/ perdas inimigas >=10, cap 3/aldeia
      sannin_note := '';
      sannin_from := case
        when coalesce((survivors->>'jonin_tai')::int,0) > 0 then 'jonin_tai'
        when coalesce((survivors->>'jonin_nin')::int,0) > 0 then 'jonin_nin'
        when coalesce((survivors->>'jonin_gen')::int,0) > 0 then 'jonin_gen'
        when coalesce((survivors->>'jonin')::int,0) > 0 then 'jonin'
        else null end;
      if win and not conquered and sannin_from is not null
         and own_total + support_total >= 10
         and coalesce((fv.data->'troops'->>'sannin')::int,0)
             + coalesce((survivors->>'sannin')::int,0) < 3
         and random() < 0.02 then
        survivors := jsonb_set(survivors, array[sannin_from],
          to_jsonb((survivors->>sannin_from)::int - 1));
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
        'loyalty', case when loyalty_before is null then null
          else jsonb_build_object('before', loyalty_before,
            'drop', loyalty_drop, 'after', loyalty_after,
            'conquered', conquered) end,
        'conquered', conquered,
        'fronts', fronts_json,
        'element', jsonb_build_object('attacker', atk_elem,
          'defender', def_elem, 'factor', elem_f),
        'night', night, 'hideout_protected', hide_prot,
        'live', jsonb_build_object('orders', live_orders_json,
          'retreat', retreat),
        'attacker', jsonb_build_object(
          'village', fv.name, 'x', fv.x, 'y', fv.y, 'owner', atk_owner_name,
          'troops', troops, 'survivors', battle_survivors,
          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(battle_survivors))),
        'defender', jsonb_build_object(
          'village', tv.name, 'x', tv.x, 'y', tv.y, 'owner', def_owner_name,
          'troops', def_troops_before, 'survivors', tv.data->'troops',
          'support_genin', support_total, 'support_homes', support_homes,
          'support_survivors', support_survivors,
          'total', own_total + support_total,
          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'))
            + support_survivors),
        'leader', jsonb_build_object(
          'attacker', case when atk_leader.owner is null then null else jsonb_build_object(
            'name', atk_leader.name, 'title', private.leader_title(atk_leader.ordinal),
            'ordinal', atk_leader.ordinal, 'element', atk_leader.element,
            'specialty', atk_leader.specialty, 'relic', atk_leader.relic,
            'level', atk_leader.level, 'xp_gain', atk_xp_gain,
            'fell', atk_leader_fell) end,
          'defender', case when def_leader.owner is null then null else jsonb_build_object(
            'name', def_leader.name, 'title', private.leader_title(def_leader.ordinal),
            'ordinal', def_leader.ordinal, 'element', def_leader.element,
            'specialty', def_leader.specialty, 'relic', def_leader.relic,
            'level', def_leader.level, 'xp_gain', def_xp_gain,
            'fell', def_leader_fell) end));
      perform private.report(m.owner,
        case when conquered then '🏯 Aldeia conquistada'
             when retreat then 'Recuo'
             when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || combat_note || live_note || support_note || sannin_note || leader_note || loyalty_note,
        battle || jsonb_build_object('viewer_side', 'attacker'));
      if old_owner is not null and old_owner <> m.owner then
        perform private.report(old_owner,
          case when conquered then '🏯 Aldeia perdida — conquistada'
               when loyalty_before is not null
                 then '🏯 Lealdade caiu para ' || loyalty_after
               when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || ' (' || tv.x || '|' || tv.y || '). Saque: ' ||
          loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || leader_note || loyalty_note
          || case when conquered and not exists (
                   select 1 from private.villages vv
                    where vv.owner = old_owner and vv.id <> tv.id)
               then ' Era sua última aldeia: abra o jogo e funde uma nova aldeia (sem precisar de convite).'
               else '' end,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      if def_leader.owner is not null
         and def_leader.owner is distinct from tv.owner
         and def_leader.owner is distinct from m.owner then
        perform private.report(def_leader.owner,
          case when def_leader_fell then 'HOKAGE caiu' else 'HOKAGE defendeu aldeia aliada' end,
          'Seu HOKAGE ' || def_leader.name || ' ('
          || private.leader_title(def_leader.ordinal) || ') '
          || case when def_leader_fell
               then 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || ') — morte permanente. Um sucessor pode ser criado na Torre do Hokage.'
               else 'defendeu ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || '), sobreviveu e ganhou ' || def_xp_gain || ' XP.' end,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      dist := sqrt(power(tv.x - fv.x, 2) + power(tv.y - fv.y, 2));
      select max((private.units()->key->>'spd')::numeric) into spd
        from jsonb_object_keys(troops) as key where (troops->>key)::int > 0;
      -- volta mesmo se as tropas zerarem, desde que o HOKAGE sobreviva;
      -- em conquista não há retorno (guarnição + HOKAGE apoiando)
      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)) then
        insert into private.marches(owner, from_v, to_v, kind, troops, loot, depart_ms, arrive_ms, meta)
        values (m.owner, m.to_v, m.from_v, 'return',
          coalesce((select jsonb_object_agg(key, value::int)
                      from jsonb_each_text(survivors) where value::int > 0), '{}'::jsonb),
          to_jsonb(loot), private.now_ms(),
          private.now_ms() + (dist * coalesce(spd,10) * 60000 / speed)::bigint,
          case when atk_leader_back then jsonb_build_object('leader', true)
               else '{}'::jsonb end);
      end if;
    end if;
    update private.villages set data = fv.data where id = fv.id;
    if conquered then
      update private.villages set data = tv.data, owner = m.owner
       where id = tv.id;
    else
      update private.villages set data = tv.data where id = tv.id;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function private.process_due_events() from public, anon, authenticated;

-- ===== get_state: base 013 (sem mudança; expiração roda no process) =====
create or replace function public.get_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record;
  leader_obj jsonb; lineage jsonb; next_ord int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  perform private.leader_tick();
  for v in select * from private.villages where owner = uid for update loop
    update private.villages set data = private.tick_data(v.data) where id = v.id;
  end loop;
  select private.leader_json(l) into leader_obj
    from private.leaders l where l.owner = uid and l.alive;
  select coalesce(jsonb_agg(private.leader_json(l) order by l.ordinal), '[]'::jsonb),
         coalesce(max(l.ordinal),0) + 1
    into lineage, next_ord
    from private.leaders l where l.owner = uid;
  return jsonb_build_object(
    'serverTime', private.now_ms(),
    'world', jsonb_build_object('min',450,'max',549,'cx',500,'cy',500,
      'speed',(select world_speed from private.game_config where id=1),
      'timezone',(select timezone from private.game_config where id=1)),
    'villages', coalesce((select jsonb_agg(to_jsonb(vv) order by vv.id)
      from private.villages vv where vv.owner = uid), '[]'::jsonb),
    'marches', coalesce((select jsonb_agg(jsonb_build_object(
        'id',mm.id,'from_v',mm.from_v,'to_v',mm.to_v,'kind',mm.kind,
        'troops',mm.troops,'loot',mm.loot,'meta',mm.meta,
        'depart_ms',mm.depart_ms,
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
    'leader', leader_obj,
    'leader_lineage', lineage,
    'next_ordinal', next_ord,
    'me', (select name from private.players where user_id = uid),
    'unread_msgs', (select count(*) from private.messages
                     where to_user = uid and not read),
    'clan_id', private.my_clan(uid),
    'unread_notifs', (select count(*) from private.notifications
                     where account = uid and not read),
    'live_battles', coalesce((select jsonb_agg(jsonb_build_object(
        'march_id', mm.id,
        'side', case when mm.owner = uid then 'attacker' else 'defender' end,
        'from_name', fv.name, 'from_x', fv.x, 'from_y', fv.y,
        'to_name', tv.name, 'to_x', tv.x, 'to_y', tv.y,
        'arrive_ms', mm.arrive_ms,
        'troops', case when mm.owner = uid then mm.troops else null end,
        'leader', coalesce((mm.meta->>'leader')::boolean,false),
        'my_orders', coalesce((select jsonb_agg(jsonb_build_object(
            'phase', lo.phase, 'action', lo.action) order by lo.phase)
          from private.live_orders lo
         where lo.march_id = mm.id and lo.account = uid), '[]'::jsonb))
        order by mm.arrive_ms)
      from private.marches mm
      join private.villages fv on fv.id = mm.from_v
      join private.villages tv on tv.id = mm.to_v
     where mm.kind = 'attack' and not mm.done
       and mm.arrive_ms > private.now_ms()
       and mm.arrive_ms <= private.now_ms() + 90000
       and mm.owner is not null and tv.owner is not null
       and (mm.owner = uid or tv.owner = uid)), '[]'::jsonb),
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
end $$;

-- ===== map_around: base 013 + bônus ⭐ + pontos do Mercado =====
create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb; revealed jsonb; posts jsonb;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        private.village_element(v.data, v.x, v.y) as element,
        coalesce(v.data->>'bonus',
          case when v.owner is null then private.bonus_kind(v.x, v.y) end)
          as bonus,
        coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market')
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
          'element', private.village_element('{}'::jsonb, xx, yy),
          'bonus', private.bonus_kind(xx, yy),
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
        and (sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
          or sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5));
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

-- ===== migração de dados =====
-- abandonadas já materializadas ganham o bônus determinístico do campo;
-- ao conquistar, data.bonus fica e a produção continua bonificada.
update private.villages
   set data = jsonb_set(data, '{bonus}',
     to_jsonb(private.bonus_kind(x, y)))
 where owner is null and private.bonus_kind(x, y) is not null
   and coalesce(data->>'bonus','') = '';
-- aldeias existentes ganham market 0 (build também criaria a chave)
update private.villages
   set data = jsonb_set(data, '{b,market}', to_jsonb(0))
 where not (coalesce(data->'b','{}'::jsonb) ? 'market');

-- ===== grants =====
revoke all on function private.buildings(), private.fresh_village(),
  private.village_points(jsonb), private.tick_data(jsonb),
  private.pop_used(bigint,jsonb), private.ensure_abandoned(int,int),
  private.process_due_events(), private.bonus_kind(int,int),
  private.bonus_factor(jsonb,int), private.bonus_label(text),
  private.merchants_used(bigint), private.market_tick()
  from public, anon, authenticated;
revoke all on function public.build(bigint,text),
  public.get_state(), public.map_around(int,int),
  public.market_list(bigint),
  public.market_create(bigint,int,int,int,int,int),
  public.market_cancel(bigint), public.market_accept(bigint,bigint),
  public.npc_trade(bigint,int,int,int),
  public.demolish(bigint,text), public.rename_village(bigint,text)
  from public, anon;
grant execute on function public.build(bigint,text),
  public.get_state(), public.map_around(int,int),
  public.market_list(bigint),
  public.market_create(bigint,int,int,int,int,int),
  public.market_cancel(bigint), public.market_accept(bigint,bigint),
  public.npc_trade(bigint,int,int,int),
  public.demolish(bigint,text), public.rename_village(bigint,text)
  to authenticated;
