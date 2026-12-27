-- Império Shinobi — migração 018: FERIDOS (incapacitação) + HOSPITAL
-- Sistema do João (2026-12-27): parte das perdas em batalha NÃO morre,
-- fica incapacitada, precisa de tempo p/ se recuperar e voltar às
-- tropas; o HOSPITAL reduz esse tempo e aumenta a capacidade.
--
-- NÚMEROS (documentados p/ balancear depois):
-- * Incapacitados: ATACANTE 40% das perdas · DEFENSOR em casa 55%
--   das perdas das tropas próprias (defende em casa, recolhe melhor).
--   Apoio estacionado/vizinho e aldeia abandonada: 0% (v1; abandonada
--   não recupera, senão farm infinito). Emissário e Hokage: nunca
--   (Hokage que cai morre, permanente, como antes).
-- * Capacidade de feridos por aldeia: 10 + 30 × nível do Hospital.
--   Excedente da capacidade MORRE (não cabe no hospital).
-- * Recuperação gradual, 1 a 1 por tipo de unidade, tempo base por
--   ferido SEM hospital: Genin 20min · Chunin 30min · ANBU 45min ·
--   Jonin 60min · Sannin 4h. Hospital: +25% velocidade por nível
--   (nível 4 = metade do tempo; nível 20 = 1/6).
-- * Ferido ocupa população (continua sendo seu ninja).
-- * Ferido do atacante volta carregado com a marcha de retorno e entra
--   no hospital da aldeia de origem ao chegar (em conquista, fica na
--   aldeia conquistada). Ferido do defensor entra no hospital na hora.
-- * Relatório: battle.attacker/defender ganham wounded {chave:n},
--   wounded_total e dead_total (mortos = perdas - feridos).
-- * Hospital Shinobi: max 20, custo base 160/120/80, t35, pop 6,
--   requer Torre do Hokage 3. Pontos como os outros prédios.
--
-- process_due_events NÃO é substituída (corpo vivo diverge da 015):
-- as baixas nascem lá dentro, então esta migration aplica PATCHES
-- GUARDADOS por âncora exata (textos da 015). Cada patch emite NOTICE
-- '018 patch aplicado: X' ou '018 PATCH NÃO APLICADO: X'. Se algum não
-- casar no corpo vivo: NÃO publicar o cliente de feridos até o pai
-- adaptar o patch lendo o corpo vivo (nunca reescrever de memória).
-- Idempotente (marker atk_wounded). Backup antes, como sempre.

-- ===== prédio + pontos + aldeia nova =====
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
           "market":{"max":25,"cost":[100,80,40],"t":25,"pop":5,"req":{"main":3,"warehouse":2}},
           "hospital":{"max":20,"cost":[160,120,80],"t":35,"pop":6,"req":{"main":3}}}'::jsonb $$;

create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market','hospital')
      and e.value ~ '^-?[0-9]+$'), 0) $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0,"academia":0,"hideout":0,"market":0,"hospital":0}'::jsonb,
    'troops', '{"genin":30,"chunin_fogo":0,"chunin_agua":0,"chunin_terra":0,"chunin_raio":0,"chunin_vento":0,"anbu":0,"sannin":0,"emissario":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'woundedQ', '[]'::jsonb, 'loyalty', 100, 'element', 'fogo') $$;

-- ===== helpers de feridos =====
create or replace function private.wounded_cap(d jsonb) returns int
language sql immutable as $$
  select 10 + 30 * coalesce((d->'b'->>'hospital')::int,0) $$;
create or replace function private.wounded_total(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((q->>'left')::int)
    from jsonb_array_elements(coalesce(d->'woundedQ','[]'::jsonb)) q),0) $$;
create or replace function private.wounded_per(k text) returns numeric
language sql immutable as $$ select case
  when k like 'sannin%' then 14400
  when k like 'jonin%' then 3600
  when k = 'anbu' then 2700
  when k like 'chunin%' then 1800
  else 1200 end $$;
-- enfileira feridos respeitando a capacidade; devolve {data, added}
create or replace function private.wounded_enqueue(d jsonb, w jsonb)
returns jsonb language plpgsql as $$
declare room int; e record; take_n int; added jsonb := '{}'::jsonb;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  room := greatest(0, private.wounded_cap(d) - private.wounded_total(d));
  for e in select key, value::int as n from jsonb_each_text(coalesce(w,'{}'::jsonb))
           where value::int > 0 order by key loop
    take_n := least(e.n, room);
    if take_n > 0 then
      d := jsonb_set(d, '{woundedQ}',
        coalesce(d->'woundedQ','[]'::jsonb) || jsonb_build_array(
          jsonb_build_object('unit', e.key, 'left', take_n,
            'per', private.wounded_per(e.key),
            'next', private.now_ms() + (private.wounded_per(e.key) * 1000
              / (1 + 0.25 * coalesce((d->'b'->>'hospital')::int,0))
              / speed)::bigint)));
      added := jsonb_set(added, array[e.key], to_jsonb(take_n));
      room := room - take_n;
    end if;
  end loop;
  return jsonb_build_object('data', d, 'added', added);
end $$;
revoke all on function private.wounded_cap(jsonb), private.wounded_total(jsonb),
  private.wounded_per(text), private.wounded_enqueue(jsonb,jsonb)
  from public, anon, authenticated;

-- ===== recuperação no tick + população =====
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
  d := jsonb_set(d, '{trainQ}', newq);
  -- FERIDOS (018): voltam às tropas aos poucos; Hospital acelera
  -- (+25%/nível). per = segundos base por ferido (sem hospital).
  newq := '[]'::jsonb;
  for q in select value from jsonb_array_elements(coalesce(d->'woundedQ','[]'::jsonb)) loop
    left_n := (q->>'left')::int; next_ms := (q->>'next')::bigint;
    while left_n > 0 and next_ms <= t loop
      d := jsonb_set(d, array['troops', q->>'unit'],
        to_jsonb(coalesce((d->'troops'->>(q->>'unit'))::int,0) + 1));
      left_n := left_n - 1;
      next_ms := next_ms + ((q->>'per')::numeric * 1000
        / (1 + 0.25 * coalesce((d->'b'->>'hospital')::int,0)) / speed)::bigint;
    end loop;
    if left_n > 0 then
      newq := newq || jsonb_build_array(jsonb_set(jsonb_set(q,'{left}',to_jsonb(left_n)),'{next}',to_jsonb(next_ms)));
    end if;
  end loop;
  return jsonb_set(d, '{woundedQ}', newq);
end $$;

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
  for q in select value from jsonb_array_elements(coalesce(d->'woundedQ','[]'::jsonb)) loop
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
  -- apoio estacionado (015): continua ocupando população da origem
  for m in select troops from private.stationed_troops
            where from_v = p_village loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  return total;
end $$;

-- aldeias existentes ganham hospital 0 / woundedQ vazio (idempotente)
update private.villages set data = jsonb_set(
    jsonb_set(data, array['b','hospital'],
      to_jsonb(coalesce((data->'b'->>'hospital')::int,0))),
    '{woundedQ}', coalesce(data->'woundedQ','[]'::jsonb))
 where not (data->'b' ? 'hospital') or not (data ? 'woundedQ');

-- ===== patches guardados no process_due_events =====
do $$
declare def text; a text; r text; applied int := 0;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise notice '018: process_due_events não existe — patches pulados'; return; end if;
  if position('atk_wounded' in def) > 0 then
    raise notice '018: patches de feridos já aplicados'; return; end if;

  -- P1 variáveis
  a := 'od_atk_gain int; od_def_gain int; sup_leader record;';
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P1 variáveis'; return; end if;
  def := replace(def, a, a || ' atk_wounded jsonb; def_wounded jsonb; def_own_before jsonb; wres jsonb;');
  applied := applied + 1; raise notice '018 patch aplicado: P1 variáveis';

  -- P2 feridos do atacante (40% das perdas, teto = capacidade em casa)
  a := $x$      if emissary_n > 0 then
        survivors := jsonb_set(survivors, '{emissario}',
          to_jsonb(case when win and atk_loss <= 0.5 then 1 else 0 end));
      end if;$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P2 atacante'; return; end if;
  r := a || $x$
      atk_wounded := '{}'::jsonb;
      if m.owner is not null then
        select coalesce(jsonb_object_agg(key, w), '{}'::jsonb) into atk_wounded
          from (select e.key,
                  floor(greatest(0, e.value::int
                    - coalesce((survivors->>e.key)::int,0)) * 0.40)::int as w
                  from jsonb_each_text(troops) e
                 where e.key <> 'emissario') s where w > 0;
        -- teto da capacidade do hospital da aldeia de origem
        wres := private.wounded_enqueue(fv.data, atk_wounded);
        atk_wounded := wres->'added';
      end if;$x$;
  def := replace(def, a, r);
  applied := applied + 1; raise notice '018 patch aplicado: P2 atacante';

  -- P3 feridos do defensor (55% das perdas próprias, só jogador)
  a := $x$      for k in select jsonb_object_keys(tv.data->'troops') loop
        wsum := share_f[1]*private.def_factor(k,1)$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P3 snapshot'; return; end if;
  def := replace(def, a, '      def_own_before := tv.data->''troops'';' || chr(10) || a);
  a := '      for pst in select * from private.stationed_troops';
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P3 defensor'; return; end if;
  r := $x$      def_wounded := '{}'::jsonb;
      if tv.owner is not null then
        select coalesce(jsonb_object_agg(key, w), '{}'::jsonb) into def_wounded
          from (select e.key,
                  floor(greatest(0, e.value::int
                    - coalesce((tv.data->'troops'->>e.key)::int,0)) * 0.55)::int as w
                  from jsonb_each_text(coalesce(def_own_before,'{}'::jsonb)) e
                 where e.key <> 'emissario') s where w > 0;
        wres := private.wounded_enqueue(tv.data, def_wounded);
        tv.data := wres->'data'; def_wounded := wres->'added';
      end if;
$x$ || a;
  def := replace(def, a, r);
  applied := applied + 1; raise notice '018 patch aplicado: P3 defensor';

  -- P4 relatório: mortos x feridos separados
  a := $x$          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(battle_survivors))),$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P4 relatório atacante'; return; end if;
  r := $x$          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'wounded', coalesce(atk_wounded,'{}'::jsonb),
          'wounded_total', coalesce((select sum(value::int) from jsonb_each_text(coalesce(atk_wounded,'{}'::jsonb))),0),
          'dead_total', greatest(0, (select coalesce(sum(value::int),0) from jsonb_each_text(troops))
            - (select coalesce(sum(value::int),0) from jsonb_each_text(battle_survivors))
            - coalesce((select sum(value::int) from jsonb_each_text(coalesce(atk_wounded,'{}'::jsonb))),0)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(battle_survivors))),$x$;
  def := replace(def, a, r);
  a := $x$          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(def_all_surv))
            + support_survivors),$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P4 relatório defensor'; return; end if;
  r := $x$          'wounded', coalesce(def_wounded,'{}'::jsonb),
          'wounded_total', coalesce((select sum(value::int) from jsonb_each_text(coalesce(def_wounded,'{}'::jsonb))),0),
          'dead_total', greatest(0, own_total
            - (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'))
            - coalesce((select sum(value::int) from jsonb_each_text(coalesce(def_wounded,'{}'::jsonb))),0)),
          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(def_all_surv))
            + support_survivors),$x$;
  def := replace(def, a, r);
  applied := applied + 1; raise notice '018 patch aplicado: P4 relatório';

  -- P5 feridos do atacante voltam carregados (ou ficam na conquistada)
  a := $x$      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)) then$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P5 retorno'; return; end if;
  r := $x$      if conquered and coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb then
        wres := private.wounded_enqueue(tv.data, atk_wounded);
        tv.data := wres->'data';
      end if;
      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)
         or coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb) then$x$;
  def := replace(def, a, r);
  a := $x$          case when atk_leader_back then jsonb_build_object('leader', true)
               else '{}'::jsonb end);$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P5 meta'; return; end if;
  r := $x$          jsonb_build_object('leader', atk_leader_back,
            'wounded', coalesce(atk_wounded,'{}'::jsonb)));$x$;
  def := replace(def, a, r);
  applied := applied + 1; raise notice '018 patch aplicado: P5 retorno';

  -- P6 chegada do retorno: feridos entram no hospital
  a := $x$      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'home', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
      end if;$x$;
  if position(a in def) = 0 then raise notice '018 PATCH NÃO APLICADO: P6 chegada'; return; end if;
  r := a || $x$
      if coalesce(m.meta->'wounded','{}'::jsonb) <> '{}'::jsonb then
        wres := private.wounded_enqueue(tv.data, m.meta->'wounded');
        tv.data := wres->'data';
      end if;$x$;
  def := replace(def, a, r);
  applied := applied + 1; raise notice '018 patch aplicado: P6 chegada';

  execute def;
  raise notice '018: % patches de feridos aplicados no process', applied;
end $$;

revoke all on function private.buildings(), private.village_points(jsonb),
  private.fresh_village(), private.tick_data(jsonb),
  private.pop_used(bigint,jsonb)
  from public, anon, authenticated;
