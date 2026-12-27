-- Império Shinobi — migração 012: CONQUISTA DE ALDEIAS
-- Emissário (nobre) + Academia Ninja + lealdade + conquista + refundar.
--
-- Desenho (fiel TW, auditoria de balanceamento, sem moedas de ouro):
-- * Academia Ninja: req Torre do Hokage 15 + Quartel 10 (sem Forja no
--   online), max 20, custo base 220/160/90, t 40, pop 8 (curva dos
--   outros edifícios; custo sobe ×1.26/nível como todos).
-- * Emissário: custo 20000/25000/20000, pop 100, 35 min/campo,
--   atk 30/def 100/loot 0, treino 3h base (Academia acelera ×0.94/nível,
--   como o Quartel acelera o Genin). Req Academia 1. Treina direto
--   (train), não é promoção.
-- * Um Emissário por marcha (validado no march), só em ataque. Ele
--   sobrevive se o atacante vence sem perder mais da metade da força
--   (regra TW; com floor() de 1 unidade ele nunca sobreviveria).
-- * Vitória com Emissário sobrevivente: lealdade −20..35 determinístico
--   pela marcha (hash de id+arrive); HOKAGE atacante vivo com Cetro do
--   Emissário: queda mínima 30. Emissário consumido sempre que derruba
--   lealdade/conquista; morre se a batalha é perdida ou ele cai.
-- * Lealdade regenera +1/hora até 100 no tick_data (fração guardada).
-- * Lealdade <= 0: CONQUISTA — dono muda p/ o atacante, lealdade 25,
--   sobreviventes viram guarnição (não voltam), saque não volta,
--   Emissário consumido, HOKAGE atacante fica apoiando, apoios de
--   terceiros a caminho voltam p/ origem (com notificação), ANBU
--   posicionados do antigo dono a partir da aldeia são cancelados,
--   HOKAGE defensor sobrevivente volta p/ casa (nova casa se a
--   conquistada era a dele e ele tem outra; sem outra, fica apoiando
--   em exílio até refundar e usar o recall).
-- * Última aldeia pode ser conquistada (TW permite): antigo dono é
--   notificado e funda nova aldeia sem código via refound_village()
--   (campo livre 8–25 do centro, aldeia inicial padrão). Mundo fechado
--   continua: quem nunca entrou precisa de convite.
-- * Relatórios mostram lealdade antes→depois; sino do defensor recebe
--   '🏯 Lealdade caiu para X' / '🏯 Aldeia perdida — conquistada' via
--   private.report (011); atacante '🏯 Aldeia conquistada'. Battle json
--   ganha loyalty {before,drop,after,conquered} e conquered.
--
-- Diff sobre as funções vigentes (cópias com patch cirúrgico):
-- * private.buildings/fresh_village/village_points (010): +academia,
--   +emissario nas tropas iniciais.
-- * private.units (008): +emissario.
-- * private.tick_data (restauração bloco 06): +lealdade +1/h;
--   buildQ com chave ausente (academia) não vira null.
-- * public.train (008): aceita emissario; req com coalesce (chave
--   ausente = 0, senão null<1 liberava treino sem Academia);
--   tempo do emissário acelera pela Academia.
-- * public.march (011): valida 1 emissário/marcha e nada de apoio.
-- * public.refound_village: NOVA.
-- * private.process_due_events (010): bloco lealdade/conquista após o
--   saque e antes do Sannin (Sannin não roda em conquista); battle
--   json +loyalty/conquered; títulos/notas de relatório; sem marcha de
--   retorno em conquista; troca de dono no update final.
-- * public.get_state (011): +'me' (nome do jogador ou null) p/ cliente
--   distinguir "nunca entrou" de "perdeu a última aldeia".
-- * private.report (011): kind 'conquest'/'loyalty' p/ ícone do sino.
-- * public.map_around (010): pontos/níveis incluem academia;
--   parênteses do exists do ANBU (precedência AND/OR).
-- Não altera tabelas nem dados existentes; aldeias antigas sem as
-- chaves academia/emissario são tratadas com coalesce em todo o fluxo.
-- NÃO EXECUTAR sem o fluxo combinado: blocos exatos + inventário +
-- teste API + teste no jogo real.

-- ===== edifícios: base 010 + Academia Ninja =====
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
           "academia":{"max":20,"cost":[220,160,90],"t":40,"pop":8,"req":{"main":15,"barracks":10}}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0,"academia":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0,"jonin":0,"anbu":0,"sannin":0,"emissario":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100) $$;

create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia')
      and e.value ~ '^-?[0-9]+$'), 0) $$;
revoke all on function private.village_points(jsonb) from public, anon, authenticated;

-- ===== unidades: base 008 + Emissário =====
create or replace function private.units() returns jsonb language sql immutable as $$
  select '{"genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1}},
           "chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5}},
           "jonin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"from":"chunin","req":{"barracks":15}},
           "anbu":{"atk":40,"def":40,"spd":9,"loot":0,"pop":2,"cost":[400,300,400],"t":60,"from":"jonin"},
           "sannin":{"atk":600,"def":400,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0},
           "emissario":{"atk":30,"def":100,"spd":35,"loot":0,"pop":100,"cost":[20000,25000,20000],"t":180,"req":{"academia":1}}}'::jsonb $$;

-- ===== tick_data: base restauração bloco 06 + lealdade +1/h =====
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
      res[i] + private.prod((d->'b'->>keys[i])::int) * speed * dt / 3600);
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
    d := jsonb_set(d, array['b', q->>'b'],
      to_jsonb(coalesce((d->'b'->>(q->>'b'))::int,0) + 1));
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

-- ===== train: base 008, aceita emissario (Academia acelera) =====
create or replace function public.train(p_village bigint, p_unit text, p_qty int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; cfg jsonb := private.units()->p_unit;
  cost numeric[]; per numeric; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found or cfg is null or p_qty <= 0 then raise exception 'pedido inválido'; end if;
  if p_unit not in ('genin','emissario') then
    raise exception 'só Genin e Emissário treinam direto — promova 1 pra 1'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if coalesce((v.data->'b'->>k)::int,0) < (cfg->'req'->>k)::int then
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
  -- Genin acelera com o Quartel; Emissário acelera com a Academia (3h base)
  per := (cfg->>'t')::numeric * 60
       * power(0.94, coalesce((v.data->'b'->>
           case when p_unit = 'emissario' then 'academia' else 'barracks' end)::int,0))
       / speed;
  v.data := jsonb_set(v.data, '{trainQ}', (v.data->'trainQ') || jsonb_build_array(
    jsonb_build_object('unit',p_unit,'left',p_qty,'per',per,
      'next', private.now_ms() + (per*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true);
end $$;

-- ===== march: base 011 + regra do Emissário =====
create or replace function public.march(p_village bigint, p_x int, p_y int,
  p_kind text, p_troops jsonb, p_leader boolean default false) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target_id bigint; target_owner uuid;
  k text; dist numeric; spd numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  support jsonb := jsonb_build_object('genin',0,'supporters',0);
  troops_total int; l_ord int; target_name text;
begin
  perform private.process_due_events();
  perform private.leader_tick();
  p_troops := coalesce(p_troops, '{}'::jsonb);
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  for k in select jsonb_object_keys(p_troops) loop
    if private.units()->k is null
       or coalesce((v.data->'troops'->>k)::int,0) < (p_troops->>k)::int
       or (p_troops->>k)::int < 0 then raise exception 'tropas insuficientes'; end if;
  end loop;
  select coalesce(sum(value::int),0) into troops_total
    from jsonb_each_text(p_troops);
  if troops_total <= 0 and not coalesce(p_leader,false) then
    raise exception 'envie tropas ou o HOKAGE'; end if;
  if coalesce((p_troops->>'emissario')::int,0) > 1 then
    raise exception 'um Emissário por marcha — mande em trem, um comando de cada vez'; end if;
  if coalesce((p_troops->>'emissario')::int,0) > 0 and p_kind = 'support' then
    raise exception 'Emissário não vai em apoio — ele só marcha para conquistar'; end if;
  if coalesce(p_leader,false) then
    select ordinal into l_ord from private.leaders
     where owner = uid and alive and status = 'home' and at_v = v.id
     for update;
    if not found then
      raise exception 'HOKAGE indisponível: precisa estar em casa nesta aldeia (não marcha em sintonização, apoio ou outra marcha)';
    end if;
  end if;
  select id, owner, name into target_id, target_owner, target_name
    from private.villages where x = p_x and y = p_y;
  if target_id is null then target_id := private.ensure_abandoned(p_x, p_y); end if;
  if target_id is null then raise exception 'não há aldeia nesse campo'; end if;
  if target_id = v.id then raise exception 'destino é a própria aldeia'; end if;
  if p_kind = 'attack' and target_owner = uid then raise exception 'não ataque a si mesmo'; end if;
  for k in select jsonb_object_keys(p_troops) loop
    v.data := jsonb_set(v.data, array['troops',k],
      to_jsonb(coalesce((v.data->'troops'->>k)::int,0) - (p_troops->>k)::int));
  end loop;
  update private.villages set data = v.data where id = v.id;
  dist := sqrt(power(p_x - v.x,2) + power(p_y - v.y,2));
  select max((private.units()->key->>'spd')::numeric) into spd
    from jsonb_object_keys(p_troops) as key where (p_troops->>key)::int > 0;
  spd := coalesce(spd, 10);
  arrive := private.now_ms() + (dist * spd * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
    values (uid, v.id, target_id, case when p_kind='support' then 'support' else 'attack' end,
            p_troops, private.now_ms(), arrive,
            case when coalesce(p_leader,false)
                 then jsonb_build_object('leader', true) else '{}'::jsonb end)
    returning id into mid;
  if coalesce(p_leader,false) then
    update private.leaders set status = 'marching'
     where owner = uid and ordinal = l_ord;
  end if;
  if p_kind <> 'support' and target_owner is null then
    support := private.dispatch_abandoned_support(mid, target_id, p_troops, arrive, dist);
  end if;
  if target_owner is not null and target_owner <> uid then
    perform private.notify(target_owner,
      case when p_kind = 'support' then 'support' else 'attack_incoming' end,
      case when p_kind = 'support' then 'Apoio a caminho' else '⚔️ Ataque a caminho' end,
      (select name from private.players where user_id = uid) || ' · ' || v.name ||
      ' (' || v.x || '|' || v.y || ') → ' || coalesce(target_name,'sua aldeia') ||
      ' (' || p_x || '|' || p_y || '). Chega em ' ||
      to_char(to_timestamp(arrive/1000.0) at time zone 'America/Belem','DD/MM HH24:MI') ||
      '. Tropas desconhecidas.');
  end if;
  return jsonb_build_object('ok', true, 'march', mid, 'arrive', arrive,
    'distance', dist, 'leader', coalesce(p_leader,false),
    'abandoned_support', support);
end $$;

-- ===== refound_village: quem perdeu a última aldeia funda outra =====
-- Já é jogador do mundo (tem linha em players) mas ficou sem aldeia:
-- funda sem código de convite, em campo livre perto do centro (500|500),
-- com a aldeia inicial padrão. Nome mantido. Quem nunca entrou usa
-- register_with_invite (mundo fechado continua fechado).
create or replace function public.refound_village() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); pname text; f record; vid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select name into pname from private.players where user_id = uid;
  if pname is null then
    raise exception 'você ainda não entrou no mundo — use um convite'; end if;
  if exists (select 1 from private.villages where owner = uid) then
    raise exception 'você já tem aldeia'; end if;
  select * into f from private.free_field_near(500, 500);
  if not found then raise exception 'sem campo livre perto do centro'; end if;
  insert into private.villages(owner, name, x, y, data)
    values (uid, 'Aldeia de ' || pname, f.x, f.y, private.fresh_village())
    returning id into vid;
  insert into private.audit_log(account, at_ms, action, detail)
    values (uid, private.now_ms(), 'refound',
            jsonb_build_object('x', f.x, 'y', f.y));
  perform private.notify(uid, 'report', 'Nova aldeia fundada',
    'Sua nova aldeia nasceu em ' || f.x || '|' || f.y
    || '. Reconstrua e retome o que é seu.');
  return jsonb_build_object('ok', true, 'village', vid,
    'spawn', jsonb_build_object('x', f.x, 'y', f.y));
end $$;

-- ===== process_due_events: base 010 + lealdade/conquista =====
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
      atk := 0; def := 20 + 50 * (tv.data->'b'->>'wall')::int;
      for k in select jsonb_object_keys(troops) loop
        atk := atk + (private.units()->k->>'atk')::numeric * (troops->>k)::int; end loop;
      if atk_leader.owner is not null then
        atk := atk * (1 + private.leader_buff(atk_leader, 'attack'))
             + private.leader_power(atk_leader, 'attack');
      end if;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        def := def + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int; end loop;
      def := def + 25 * support_total;
      if def_leader.owner is not null then
        def := def * (1 + private.leader_buff(def_leader, 'defense'))
             + private.leader_power(def_leader, 'defense');
      end if;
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
      -- Emissário é 1 só: com floor() ele nunca sobreviveria. Regra TW:
      -- sobrevive se o atacante vence sem perder mais da metade da força.
      if emissary_n > 0 then
        survivors := jsonb_set(survivors, '{emissario}',
          to_jsonb(case when win and atk_loss <= 0.5 then 1 else 0 end));
      end if;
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
      if win and not conquered and coalesce((survivors->>'jonin')::int,0) > 0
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
        'loyalty', case when loyalty_before is null then null
          else jsonb_build_object('before', loyalty_before,
            'drop', loyalty_drop, 'after', loyalty_after,
            'conquered', conquered) end,
        'conquered', conquered,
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
             when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || sannin_note || leader_note || loyalty_note,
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

-- ===== get_state: base 011 + 'me' (jogador sem aldeia) =====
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
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
end $$;

-- ===== map_around: base 010 + pontos da Academia =====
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
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia')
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
        and (sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
          or sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5));
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

-- ===== private.report: base 011 + kind conquest/loyalty =====
create or replace function private.report(acc uuid, title text, body text)
returns void language plpgsql security definer set search_path = private, public as $$
begin
  if acc is null then return; end if;
  insert into private.reports(account, at_ms, title, body)
    values (acc, private.now_ms(), title, body);
  perform private.notify(acc,
    case when title ilike '%conquistada%' or title ilike '%conquista%' then 'conquest'
         when title ilike '%lealdade caiu%' then 'loyalty'
         when title ilike '%vitória%' or title ilike '%defesa venceu%' then 'battle_win'
         when title ilike '%derrota%' or title ilike '%atacada%' then 'battle_loss'
         when title ilike '%apoio%' then 'support'
         when title ilike '%espi%' or title ilike '%anbu%' then 'spy'
         when title ilike '%hokage%' then 'leader'
         else 'report' end,
    title, body);
end $$;
create or replace function private.report(acc uuid, title text, body text, battle jsonb)
returns void language plpgsql security definer set search_path = private, public as $$
begin
  if acc is null then return; end if;
  insert into private.reports(account, at_ms, title, body, battle)
    values (acc, private.now_ms(), title, body, battle);
  perform private.notify(acc,
    case when title ilike '%conquistada%' or title ilike '%conquista%' then 'conquest'
         when title ilike '%lealdade caiu%' then 'loyalty'
         when title ilike '%vitória%' or title ilike '%defesa venceu%' then 'battle_win'
         when title ilike '%derrota%' or title ilike '%atacada%' then 'battle_loss'
         when title ilike '%apoio%' then 'support'
         when title ilike '%espi%' or title ilike '%anbu%' then 'spy'
         when title ilike '%hokage%' then 'leader'
         else 'report' end,
    title, body);
end $$;
revoke all on function private.report(uuid,text,text),
  private.report(uuid,text,text,jsonb) from public, anon, authenticated;

-- ===== grants =====
revoke all on function private.buildings(), private.fresh_village(),
  private.village_points(jsonb), private.units(), private.tick_data(jsonb),
  private.process_due_events() from public, anon, authenticated;
revoke all on function public.train(bigint,text,int),
  public.march(bigint,int,int,text,jsonb,boolean),
  public.refound_village(), public.get_state(), public.map_around(int,int)
  from public, anon;
grant execute on function public.train(bigint,text,int),
  public.march(bigint,int,int,text,jsonb,boolean),
  public.refound_village(), public.get_state(), public.map_around(int,int)
  to authenticated;
