-- Império Shinobi — migração 013: PACOTE COMBATE
-- Decisões do João (2026-12-26): sem cerco/cavalaria/arqueiros; frentes
-- Taijutsu/Ninjutsu/Genjutsu; especialidade definida na promoção a
-- Jonin; ANBU só espião; Sannin todas as especialidades + elementos.
--
-- 1) Especialidades: jonin_tai/jonin_nin/jonin_gen (atk180/def120,
--    pop2, 600/400/600, 2h, Quartel 15, sacrifica 1 Chunin).
--    promote ganha p_spec (taijutsu/ninjutsu/genjutsu); ANBU promove
--    de qualquer Jonin. Jonin existente vira jonin_tai (migração de
--    dados no fim: aldeias + marchas + fila de treino); chave legada
--    'jonin' continua aceita no combate como taijutsu.
-- 2) Combate 3 frentes (fóruns): atacante luta na frente da
--    especialidade (Genin/Chunin taijutsu; Sannin/Emissário/ANBU
--    dividem pelas 3). Defensor defende todas: plena na própria,
--    Jonin 40% fora, Genin/Chunin 30% fora do tai, Sannin/Emissário
--    100%, ANBU 40%. Defesa dividida proporcional à composição do
--    ataque: D_f = share_f × D_raw_f. Perdas por frente (perd/venc)^1.5;
--    perda da unidade ponderada pela participação nas frentes.
--    Moral/sorte/muralha como antes. Hokage: especialidade = frente
--    (plena nela, 40% fora; barreira/invocação 70% em todas).
-- 3) Elemento da aldeia (data.element, editável via set_element,
--    troca 1x/24h; abandonada por hash das coordenadas): ciclo
--    fogo>vento>raio>terra>água>fogo, ±5% no ataque total.
--    Sannin no ataque ignora desvantagem.
-- 4) Bônus noturno: chegada 00:00–08:00 America/Belem, defesa +100%
--    (só aldeia de jogador; abandonada e espionagem fora).
-- 5) Esconderijo (hideout, max 10, req Torre 1, 80/60/40, t20, pop2):
--    protege 150×1.5^(nível−1) de cada recurso do saque.
-- 6) Batalha ao vivo (jogador × jogador): tabela live_orders +
--    RPC live_order(march, phase, action). Janela 90s antes da
--    chegada, 3 fases (restam >50s / >25s / ≤25s), 3 pontos.
--    Atacante: foco_tai/nin/gen +10% na frente (1pt), tecnica
--    +15% ninjutsu (2pts), recuar (1pt: sem saque/conquista,
--    perdas pela metade). Defensor: barreira (2pts, anula tecnica),
--    reforcar +20% defesa (1pt), emboscada (1pt: se atacante focou,
--    perdas dele +25%), evacuar (1pt: saque −65%). Teto ±15% no
--    poder (foco/técnica/reforço); emboscada/evacuar/recuar fora do
--    teto. Offline = postura padrão. get_state expõe live_battles
--    (chegada ≤90s, os dois lados; defensor não vê tropas).
-- Relatório/battle json: fronts, element, night, hideout_protected,
-- live {orders, retreat} + notas no texto.
-- NÃO EXECUTAR sem o fluxo combinado: blocos exatos + inventário +
-- teste API + teste no jogo real.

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
           "academia":{"max":20,"cost":[220,160,90],"t":40,"pop":8,"req":{"main":15,"barracks":10}},"hideout":{"max":10,"cost":[80,60,40],"t":20,"pop":2,"req":{"main":1}}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0,"academia":0,"hideout":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0,"jonin_tai":0,"jonin_nin":0,"jonin_gen":0,"anbu":0,"sannin":0,"emissario":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100, 'element', 'fogo') $$;

create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout')
      and e.value ~ '^-?[0-9]+$'), 0) $$;
revoke all on function private.village_points(jsonb) from public, anon, authenticated;

create or replace function private.units() returns jsonb language sql immutable as $$
  select '{"genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1},"front":"tai"},
           "chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai"},
           "jonin_tai":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15},"front":"tai","spec":"taijutsu"},
           "jonin_nin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15},"front":"nin","spec":"ninjutsu"},
           "jonin_gen":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15},"front":"gen","spec":"genjutsu"},
           "jonin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15},"front":"tai","legacy":true},
           "anbu":{"atk":40,"def":40,"spd":9,"loot":0,"pop":2,"cost":[400,300,400],"t":60,"from_any":["jonin_tai","jonin_nin","jonin_gen","jonin"]},
           "sannin":{"atk":600,"def":400,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0,"front":"all"},
           "emissario":{"atk":30,"def":100,"spd":35,"loot":0,"pop":100,"cost":[20000,25000,20000],"t":180,"req":{"academia":1},"front":"all"}}'::jsonb $$;

-- ===== helpers de combate (013) =====
-- Frente de ataque da unidade: 1=taijutsu 2=ninjutsu 3=genjutsu 0=todas
create or replace function private.unit_front(k text) returns int
language sql immutable as $$ select case k
  when 'jonin_nin' then 2 when 'jonin_gen' then 3
  when 'sannin' then 0 when 'emissario' then 0 when 'anbu' then 0
  else 1 end $$;
-- Fator de DEFESA da unidade contra uma frente: plena na própria,
-- Jonin 40% fora, Genin/Chunin 30% fora do taijutsu, Sannin 100% todas,
-- Emissário neutro 100% todas, ANBU (só espião) 40% todas.
create or replace function private.def_factor(k text, f int) returns numeric
language sql immutable as $$ select case
  when k = 'sannin' or k = 'emissario' then 1.0
  when k = 'anbu' then 0.4
  when private.unit_front(k) = f then 1.0
  when k like 'jonin%' then 0.4
  else 0.3 end $$;
create or replace function private.element_factor(a text, d text) returns numeric
language sql immutable as $$ select case
  when a is null or d is null or a = d then 1.0
  when (a,d) in (('fogo','vento'),('vento','raio'),('raio','terra'),
                 ('terra','agua'),('agua','fogo')) then 1.05
  when (d,a) in (('fogo','vento'),('vento','raio'),('raio','terra'),
                 ('terra','agua'),('agua','fogo')) then 0.95
  else 1.0 end $$;
-- Elemento da aldeia: o salvo; abandonada/sem elemento = hash das coords
create or replace function private.village_element(d jsonb, px int, py int)
returns text language sql immutable as $$
  select coalesce(nullif(d->>'element',''),
    (array['fogo','agua','terra','raio','vento'])
      [1 + (abs(hashtextextended(px::text||':'||py::text, 13)) % 5)]) $$;
create or replace function private.hideout_protect(lvl int) returns numeric
language sql immutable as $$
  select case when coalesce(lvl,0) <= 0 then 0
              else floor(150 * power(1.5, lvl - 1)) end $$;
revoke all on function private.unit_front(text), private.def_factor(text,int),
  private.element_factor(text,text), private.village_element(jsonb,int,int),
  private.hideout_protect(int) from public, anon, authenticated;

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
                  'farm',1,'warehouse',1,'wall',wall_n,'monument',0,'academia',0,'hideout',0)
    when 1 then jsonb_build_object('main',3,'barracks',2,'wood',5,'clay',5,'iron',4,
                  'farm',3,'warehouse',4,'wall',wall_n,'monument',0,'academia',0,'hideout',0)
    else jsonb_build_object('main',6,'barracks',4,'wood',9,'clay',9,'iron',8,
                  'farm',7,'warehouse',7,'wall',wall_n,'monument',0,'academia',0,'hideout',0) end);
  d := d || jsonb_build_object('element', private.village_element('{}'::jsonb, px, py), 'abandoned', true, 'trainQ', '[]'::jsonb,
    'stationed_support', '[]'::jsonb, 'support_cooldown_until', 0);
  insert into private.villages(owner, name, x, y, data)
    values (null, 'Aldeia abandonada', px, py, d)
    on conflict (x, y) do nothing returning id into vid;
  if vid is null then select id into vid from private.villages where x = px and y = py; end if;
  return vid;
end $$;


-- ===== promote: especialidade na promoção a Jonin; ANBU de qualquer Jonin =====
drop function if exists public.promote(bigint, text, int);
create or replace function public.promote(p_village bigint, p_from text, p_qty int,
  p_spec text default null)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target text; cfg jsonb; cost numeric[]; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  target := case
    when p_from = 'genin' then 'chunin'
    when p_from = 'chunin' then case lower(coalesce(p_spec,''))
      when 'taijutsu' then 'jonin_tai' when 'tai' then 'jonin_tai'
      when 'ninjutsu' then 'jonin_nin' when 'nin' then 'jonin_nin'
      when 'genjutsu' then 'jonin_gen' when 'gen' then 'jonin_gen'
      else null end
    when p_from in ('jonin_tai','jonin_nin','jonin_gen','jonin') then 'anbu'
    else null end;
  if p_from = 'chunin' and target is null then
    raise exception 'escolha a especialidade do Jonin: taijutsu, ninjutsu ou genjutsu';
  end if;
  if target is null or p_qty <= 0 then raise exception 'promoção inválida'; end if;
  cfg := private.units()->target;
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if coalesce((v.data->'b'->>k)::int,0) < (cfg->'req'->>k)::int then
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

create or replace function public.set_element(p_village bigint, p_element text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record;
begin
  if lower(coalesce(p_element,'')) not in ('fogo','agua','terra','raio','vento') then
    raise exception 'elemento inválido: fogo, agua, terra, raio ou vento'; end if;
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  if coalesce((v.data->>'element_changed_ms')::bigint,0)
       > private.now_ms() - 24*3600*1000
     and (v.data->>'element') is distinct from lower(p_element) then
    raise exception 'elemento só pode trocar 1x a cada 24h'; end if;
  v.data := jsonb_set(v.data, '{element}', to_jsonb(lower(p_element)));
  v.data := jsonb_set(v.data, '{element_changed_ms}', to_jsonb(private.now_ms()));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'element', lower(p_element));
end $$;

-- ===== batalha ao vivo: ordens em 3 fases (janela de 90s) =====
create table if not exists private.live_orders(
  march_id bigint not null references private.marches(id) on delete cascade,
  account uuid not null,
  side text not null check (side in ('attacker','defender')),
  phase int not null check (phase between 1 and 3),
  action text not null,
  created_ms bigint not null default private.now_ms(),
  primary key (march_id, account, phase));
alter table private.live_orders enable row level security;
revoke all on private.live_orders from public, anon, authenticated;

create or replace function public.live_order(p_march bigint, p_phase int, p_action text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); m record; tv record; side_v text; remain numeric;
  cur_phase int; cost int; spent int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select * into m from private.marches where id = p_march and kind = 'attack'
    and not done for update;
  if not found then raise exception 'batalha não encontrada ou já resolvida'; end if;
  select * into tv from private.villages where id = m.to_v;
  if m.owner = uid then side_v := 'attacker';
  elsif tv.owner = uid then side_v := 'defender';
  else raise exception 'você não está nesta batalha'; end if;
  if tv.owner is null or m.owner is null then
    raise exception 'batalha ao vivo é só jogador contra jogador'; end if;
  remain := (m.arrive_ms - private.now_ms()) / 1000.0;
  if remain > 90 or remain <= 0 then
    raise exception 'ordens ao vivo só nos 90s antes da chegada'; end if;
  cur_phase := case when remain > 50 then 1 when remain > 25 then 2 else 3 end;
  if p_phase is distinct from cur_phase then
    raise exception 'fase atual é % (faltam %s)', cur_phase, ceil(remain); end if;
  cost := case p_action
    when 'foco_tai' then 1 when 'foco_nin' then 1 when 'foco_gen' then 1
    when 'tecnica' then 2 when 'recuar' then 1
    when 'barreira' then 2 when 'reforcar' then 1
    when 'emboscada' then 1 when 'evacuar' then 1 else null end;
  if cost is null then raise exception 'ação inválida'; end if;
  if side_v = 'attacker' and p_action not in
       ('foco_tai','foco_nin','foco_gen','tecnica','recuar') then
    raise exception 'ação de defensor'; end if;
  if side_v = 'defender' and p_action not in
       ('barreira','reforcar','emboscada','evacuar') then
    raise exception 'ação de atacante'; end if;
  select coalesce(sum(case action when 'tecnica' then 2 when 'barreira' then 2
                           else 1 end),0) into spent
    from private.live_orders
   where march_id = p_march and account = uid and phase <> p_phase;
  if spent + cost > 3 then
    raise exception 'pontos de comando insuficientes (3 no total)'; end if;
  insert into private.live_orders(march_id, account, side, phase, action)
  values (p_march, uid, side_v, p_phase, p_action)
  on conflict (march_id, account, phase)
    do update set action = excluded.action, created_ms = private.now_ms();
  return jsonb_build_object('ok', true, 'side', side_v, 'phase', p_phase,
    'action', p_action, 'spent', spent + cost, 'points_left', 3 - spent - cost);
end $$;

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
        || case when night then ' 🌙 Bônus noturno: defesa +100%.' else '' end;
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
        coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout')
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

-- ===== migração de dados: jonin -> jonin_tai =====
update private.villages set data = jsonb_set(
  jsonb_set(data, '{troops,jonin_tai}',
    to_jsonb(coalesce((data->'troops'->>'jonin_tai')::int,0)
           + coalesce((data->'troops'->>'jonin')::int,0))),
  '{troops}', (data->'troops') - 'jonin')
 where data->'troops' ? 'jonin';
update private.marches set troops = jsonb_set(troops, '{jonin_tai}',
    to_jsonb(coalesce((troops->>'jonin_tai')::int,0)
           + coalesce((troops->>'jonin')::int,0))) - 'jonin'
 where troops ? 'jonin';
-- fila de treino com jonin antigo vira jonin_tai
update private.villages v set data = jsonb_set(v.data, '{trainQ}',
  coalesce((select jsonb_agg(case when q->>'unit' = 'jonin'
      then jsonb_set(q, '{unit}', '"jonin_tai"') else q end)
    from jsonb_array_elements(v.data->'trainQ') q), '[]'::jsonb))
 where v.data->'trainQ' @> '[{"unit":"jonin"}]'::jsonb;

-- ===== grants =====
revoke all on function private.buildings(), private.fresh_village(),
  private.village_points(jsonb), private.units(),
  private.ensure_abandoned(int,int), private.process_due_events()
  from public, anon, authenticated;
revoke all on function public.promote(bigint,text,int,text),
  public.set_element(bigint,text), public.live_order(bigint,int,text),
  public.get_state(), public.map_around(int,int)
  from public, anon;
grant execute on function public.promote(bigint,text,int,text),
  public.set_element(bigint,text), public.live_order(bigint,int,text),
  public.get_state(), public.map_around(int,int)
  to authenticated;
