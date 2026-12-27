-- Império Shinobi — migração 025: cancelamentos + fila de treino
-- sequencial + custo de construção por prédio
-- Auditoria 2026-12-27: sem cancelar marcha/fila; treino em paralelo;
-- custo uniforme 1,26^nível para todos os prédios.
-- Assinaturas casadas com o cliente: march_cancel{p_march},
-- build_cancel{p_village,p_index}, train_cancel{p_village,p_index}
-- (p_index 0-based na fila exibida).
--
-- MARCHA: cancela ida (attack/support/spy, não trade/return/wounded);
-- tropas voltam p/ a origem (meta.home_v no ataque estacionado) em
-- marcha return com o MESMO tempo já decorrido. Apoio de abandonada
-- ligado ao ataque cancelado também volta. Hokage volta junto.
-- FILAS: reembolso parcial — item em andamento (primeiro da fila/
-- grupo já iniciado) devolve 50% dos recursos; item esperando
-- devolve 90%. Promoção cancelada devolve também os ninjas
-- sacrificados ainda na fila (1-pra-1). Itens seguintes andam p/
-- frente pelo tempo removido. Demolição cancelada: sem reembolso.
-- TREINO SEQUENCIAL (TW): fila do Quartel anda um pedido por vez, na
-- ordem; Emissário (Academia) tem fila própria em paralelo. Filas
-- paralelas já existentes serializam no primeiro tick (tempos dos
-- pedidos de trás esticam — é a correção, documentada).
-- CUSTO POR PRÉDIO: buildings() ganha 'growth' por prédio (curva
-- shinobi, não tabela TW exata); build() usa growth e guarda
-- cost/start/dur na fila p/ o cancelamento ser exato. Cliente que
-- calcula custo com 1,26 fixo vai divergir na exibição até atualizar
-- (servidor manda growth em get_state.build).
-- Patches guardados/idempotentes, falha fechado nomeando a âncora.

-- ===== buildings com growth (base 018; monument max 1 da 021) =====
create or replace function private.buildings() returns jsonb language sql immutable as $$
  select '{"main":{"max":30,"cost":[90,80,70],"t":25,"pop":5,"growth":1.26},
           "barracks":{"max":25,"cost":[200,170,90],"t":30,"pop":7,"req":{"main":3},"growth":1.26},
           "wood":{"max":30,"cost":[50,60,40],"t":15,"pop":5,"growth":1.26},
           "clay":{"max":30,"cost":[65,50,40],"t":15,"pop":5,"growth":1.265},
           "iron":{"max":30,"cost":[75,65,70],"t":18,"pop":6,"growth":1.27},
           "farm":{"max":30,"cost":[45,40,30],"t":15,"pop":0,"growth":1.30},
           "warehouse":{"max":30,"cost":[60,50,40],"t":16,"pop":0,"growth":1.22},
           "wall":{"max":20,"cost":[50,100,20],"t":25,"pop":5,"req":{"barracks":1},"growth":1.20},
           "monument":{"max":1,"cost":[300,250,200],"t":45,"pop":10,"req":{"main":5},"growth":1.26},
           "academia":{"max":20,"cost":[220,160,90],"t":40,"pop":8,"req":{"main":15,"barracks":10},"growth":1.32},
           "hideout":{"max":10,"cost":[80,60,40],"t":20,"pop":2,"req":{"main":1},"growth":1.18},
           "market":{"max":25,"cost":[100,80,40],"t":25,"pop":5,"req":{"main":3,"warehouse":2},"growth":1.24},
           "hospital":{"max":20,"cost":[160,120,80],"t":35,"pop":6,"req":{"main":3},"growth":1.24}}'::jsonb $$;
create or replace function private.build_cost(p_building text, p_lvl int)
returns numeric[] language sql immutable as $$
  select array[
    round((cfg->'cost'->>0)::numeric
          * power(coalesce((cfg->>'growth')::numeric,1.26), p_lvl)),
    round((cfg->'cost'->>1)::numeric
          * power(coalesce((cfg->>'growth')::numeric,1.26), p_lvl)),
    round((cfg->'cost'->>2)::numeric
          * power(coalesce((cfg->>'growth')::numeric,1.26), p_lvl))]
    from (select private.buildings()->p_building as cfg) s $$;
revoke all on function private.buildings(), private.build_cost(text,int)
  from public, anon, authenticated;

-- ===== tick_data: base 018 + treino sequencial por grupo =====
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
  cursor_barracks bigint := 0; cursor_academia bigint := 0; grp text;
begin
  for i in 1..3 loop
    res[i] := least(private.cap((d->'b'->>'warehouse')::int),
      res[i] + private.prod((d->'b'->>keys[i])::int)
        * private.bonus_factor(d, i) * speed * dt / 3600);
  end loop;
  d := jsonb_set(d, '{res}', to_jsonb(res));
  d := jsonb_set(d, '{updated}', to_jsonb(t));
  loyalty_now := least(100, coalesce((d->>'loyalty')::numeric,100)
    + speed * dt / 3600);
  d := jsonb_set(d, '{loyalty}', to_jsonb(loyalty_now));
  while jsonb_array_length(coalesce(d->'buildQ','[]'::jsonb)) > 0
        and ((d->'buildQ'->0)->>'end')::bigint <= t loop
    q := d->'buildQ'->0;
    d := jsonb_set(d, array['b', q->>'b'],
      to_jsonb(greatest(0, coalesce((d->'b'->>(q->>'b'))::int,0)
        + case when coalesce((q->>'demolish')::boolean,false) then -1 else 1 end)));
    d := jsonb_set(d, '{buildQ}', (d->'buildQ') - 0);
  end loop;
  -- 025: treino SEQUENCIAL por grupo (quartel x academia). Pedido de
  -- trás só começa quando o da frente termina: o 'next' dele é
  -- empurrado p/ depois do fim do anterior do mesmo grupo.
  newq := '[]'::jsonb;
  for q in select value from jsonb_array_elements(coalesce(d->'trainQ','[]'::jsonb)) loop
    left_n := (q->>'left')::int; next_ms := (q->>'next')::bigint;
    grp := case when q->>'unit' = 'emissario' then 'academia' else 'barracks' end;
    if grp = 'academia' and cursor_academia > next_ms
         - ((q->>'per')::numeric * 1000)::bigint then
      next_ms := cursor_academia + ((q->>'per')::numeric * 1000)::bigint;
    elsif grp = 'barracks' and cursor_barracks > next_ms
         - ((q->>'per')::numeric * 1000)::bigint then
      next_ms := cursor_barracks + ((q->>'per')::numeric * 1000)::bigint;
    end if;
    while left_n > 0 and next_ms <= t loop
      d := jsonb_set(d, array['troops', q->>'unit'],
        to_jsonb(coalesce((d->'troops'->>(q->>'unit'))::int,0) + 1));
      left_n := left_n - 1; next_ms := next_ms + ((q->>'per')::numeric * 1000)::bigint;
    end loop;
    if left_n > 0 then
      newq := newq || jsonb_build_array(jsonb_set(jsonb_set(q,'{left}',to_jsonb(left_n)),'{next}',to_jsonb(next_ms)));
      if grp = 'academia' then
        cursor_academia := next_ms + ((left_n - 1) * (q->>'per')::numeric * 1000)::bigint;
      else
        cursor_barracks := next_ms + ((left_n - 1) * (q->>'per')::numeric * 1000)::bigint;
      end if;
    end if;
  end loop;
  d := jsonb_set(d, '{trainQ}', newq);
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
revoke all on function private.tick_data(jsonb)
  from public, anon, authenticated;

-- ===== patches de enqueue: custo por prédio + metadados p/ cancelar =====
do $$
declare def text; a text;
begin
  -- build: custo via growth + guarda cost/start/dur na fila
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'build';
  if def is null then raise exception '025 anchor build: public.build não existe'; end if;
  if position('build_cost' in def) = 0 then
    a := $x$  cost := array[round((cfg->'cost'->>0)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>1)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>2)::numeric * power(1.26,lvl))];$x$;
    if position(a in def) = 0 then
      raise exception '025 anchor build-cost: power(1.26,lvl)';
    end if;
    def := replace(def, a, '  cost := private.build_cost(p_building, lvl); -- 025');
    a := $x$    jsonb_build_array(jsonb_build_object('b',p_building,'end',start_ms + (dur*1000)::bigint)));$x$;
    if position(a in def) = 0 then
      raise exception '025 anchor build-queue: jsonb_build_object(''b'',p_building,''end'',...)';
    end if;
    def := replace(def, a,
      $x$    jsonb_build_array(jsonb_build_object('b',p_building,'end',start_ms + (dur*1000)::bigint,'start',start_ms,'dur',(dur*1000)::bigint,'cost',to_jsonb(cost))));$x$);
    execute def;
    raise notice '025: build com growth + metadados';
  else raise notice '025: build já patchado'; end if;

  -- train: guarda custo por unidade na fila
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'train';
  if def is null then raise exception '025 anchor train: public.train não existe'; end if;
  if position('''cost'',cfg->''cost''' in def) = 0 then
    a := 'jsonb_build_object(''unit'',p_unit,''left'',p_qty,''per'',per,';
    if position(a in def) = 0 then
      raise exception '025 anchor train-queue: %', a;
    end if;
    def := replace(def, a,
      'jsonb_build_object(''unit'',p_unit,''cost'',cfg->''cost'',''left'',p_qty,''per'',per,');
    execute def;
    raise notice '025: train guarda custo';
  else raise notice '025: train já guarda custo'; end if;

  -- promote: guarda from + custo por unidade nas entradas da fila
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'promote';
  if def is null then raise exception '025 anchor promote: public.promote não existe'; end if;
  if position('''from'',p_from' in def) = 0 then
    a := '''unit'',target,''left'',p_qty,';
    if position(a in def) = 0 then
      raise exception '025 anchor promote-queue-1: %', a;
    end if;
    def := replace(def, a,
      '''unit'',target,''from'',p_from,''cost'',cfg->''cost'',''left'',p_qty,');
    a := '''unit'',target,''left'',p_qty-awakened-awakened2,';
    if position(a in def) > 0 then
      def := replace(def, a,
        '''unit'',target,''from'',p_from,''cost'',cfg->''cost'',''left'',p_qty-awakened-awakened2,');
    end if;
    a := '''unit'',target||''_''||eye_kinds[1],''left'',awakened,';
    if position(a in def) > 0 then
      def := replace(def, a,
        '''unit'',target||''_''||eye_kinds[1],''from'',p_from,''cost'',cfg->''cost'',''left'',awakened,');
    end if;
    a := '''unit'',target||''_''||eye_kinds[2],''left'',awakened2,';
    if position(a in def) > 0 then
      def := replace(def, a,
        '''unit'',target||''_''||eye_kinds[2],''from'',p_from,''cost'',cfg->''cost'',''left'',awakened2,');
    end if;
    execute def;
    raise notice '025: promote guarda from/custo';
  else raise notice '025: promote já guarda from/custo'; end if;
end $$;

-- ===== cancelar marcha de ida =====
create or replace function public.march_cancel(p_march bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); m record; sup record;
  elapsed bigint; home_v bigint; arrive bigint; tv_owner uuid;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into m from private.marches
   where id = p_march and owner = uid and not done for update;
  if not found then raise exception 'marcha não encontrada ou já chegou'; end if;
  if m.kind not in ('attack','support','spy')
     or coalesce((m.meta->>'trade')::boolean,false) then
    raise exception 'só marcha de ida (ataque/apoio/espionagem) pode ser cancelada';
  end if;
  elapsed := greatest(0, private.now_ms() - m.depart_ms);
  home_v := coalesce(case when (m.meta->>'home_v') ~ '^[0-9]+$'
                          then (m.meta->>'home_v')::bigint end, m.from_v);
  arrive := private.now_ms() + elapsed;
  update private.marches set done = true,
    meta = coalesce(meta,'{}'::jsonb) || jsonb_build_object('cancelled', true)
   where id = m.id;
  delete from private.live_orders where march_id = m.id;
  insert into private.marches(owner, from_v, to_v, kind, troops, loot,
                              depart_ms, arrive_ms, meta)
  values (uid, m.to_v, home_v, 'return', m.troops, '[0,0,0]'::jsonb,
          private.now_ms(), arrive,
          jsonb_build_object('leader',
            coalesce((m.meta->>'leader')::boolean,false),
            'cancelled_return', true, 'cancelled_march', m.id));
  -- apoio de abandonada ligado a este ataque: volta p/ casa também
  for sup in select * from private.marches
              where not done and kind = 'support'
                and coalesce((meta->>'abandoned_support')::boolean,false)
                and (meta->>'linked_march') ~ '^[0-9]+$'
                and (meta->>'linked_march')::bigint = m.id
              for update loop
    update private.marches set done = true where id = sup.id;
    insert into private.marches(owner, from_v, to_v, kind, troops,
                                depart_ms, arrive_ms, meta)
    values (null, sup.to_v, sup.from_v, 'return', sup.troops,
            private.now_ms(),
            private.now_ms() + greatest(0, private.now_ms() - sup.depart_ms),
            jsonb_build_object('abandoned_support_return', true,
                               'cancelled_return', true));
  end loop;
  -- apoio já estacionado na alvo por causa deste ataque: sai e volta
  update private.villages
     set data = jsonb_set(data, '{stationed_support}',
       coalesce((select jsonb_agg(s) from jsonb_array_elements(
                   coalesce(data->'stationed_support','[]'::jsonb)) s
                  where coalesce((s->>'linked_march')::bigint,-1) <> m.id),
                '[]'::jsonb))
   where id = m.to_v
     and exists (select 1 from jsonb_array_elements(
                   coalesce(data->'stationed_support','[]'::jsonb)) s
                  where coalesce((s->>'linked_march')::bigint,-1) = m.id);
  select owner into tv_owner from private.villages where id = m.to_v;
  if m.kind = 'attack' and tv_owner is not null and tv_owner <> uid then
    perform private.notify(tv_owner, 'attack_incoming',
      'Ataque cancelado',
      'O ataque a caminho da sua aldeia foi cancelado pelo atacante.');
  end if;
  return jsonb_build_object('ok', true, 'return_arrive_ms', arrive,
    'elapsed_ms', elapsed);
end $$;

-- ===== cancelar construção da fila =====
create or replace function public.build_cancel(
  p_village bigint, p_index int)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; q jsonb; newq jsonb := '[]'::jsonb;
  i int := 0; cost numeric[]; refund numeric[]; pct numeric;
  lvl_at int; removed_dur bigint; started boolean; e jsonb;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into v from private.villages
   where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if p_index is null or p_index < 0
     or p_index >= jsonb_array_length(coalesce(v.data->'buildQ','[]'::jsonb)) then
    raise exception 'item da fila inválido';
  end if;
  q := v.data->'buildQ'->p_index;
  started := p_index = 0
    and coalesce((q->>'start')::bigint, 0) <= private.now_ms();
  pct := case when coalesce((q->>'demolish')::boolean,false) then 0
              when started then 0.5 else 0.9 end;
  if q ? 'cost' then
    cost := array[(q->'cost'->>0)::numeric,(q->'cost'->>1)::numeric,
                  (q->'cost'->>2)::numeric];
  else
    -- fila antiga sem metadados: nível que esta obra subiria
    lvl_at := coalesce((v.data->'b'->>(q->>'b'))::int,0)
      + (select coalesce(sum(case
              when coalesce((x->>'demolish')::boolean,false) then -1 else 1 end),0)
           from jsonb_array_elements(v.data->'buildQ')
                with ordinality as y(x, ord)
          where ord - 1 < p_index and x->>'b' = q->>'b');
    cost := private.build_cost(q->>'b', greatest(0, lvl_at));
  end if;
  refund := array[floor(cost[1]*pct), floor(cost[2]*pct), floor(cost[3]*pct)];
  removed_dur := coalesce((q->>'dur')::bigint,
    (q->>'end')::bigint - coalesce(
      (select max((x->>'end')::bigint)
         from jsonb_array_elements(v.data->'buildQ')
              with ordinality as y(x, ord) where ord - 1 < p_index),
      private.now_ms()));
  removed_dur := greatest(0, removed_dur);
  for e in select value from jsonb_array_elements(v.data->'buildQ') loop
    if i <> p_index then
      if i > p_index then
        e := jsonb_set(e, '{end}',
               to_jsonb(greatest(private.now_ms(),
                                 (e->>'end')::bigint - removed_dur)));
        if e ? 'start' then
          e := jsonb_set(e, '{start}',
                 to_jsonb(greatest(private.now_ms(),
                                   (e->>'start')::bigint - removed_dur)));
        end if;
      end if;
      newq := newq || jsonb_build_array(e);
    end if;
    i := i + 1;
  end loop;
  v.data := jsonb_set(v.data, '{buildQ}', newq);
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>0)::numeric + refund[1]),
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>1)::numeric + refund[2]),
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>2)::numeric + refund[3])]));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'building', q->>'b',
    'refund_pct', pct * 100, 'refund', to_jsonb(refund));
end $$;

-- ===== cancelar treino/promoção da fila =====
create or replace function public.train_cancel(
  p_village bigint, p_index int)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; q jsonb; newq jsonb := '[]'::jsonb;
  i int := 0; unit_cost numeric[]; refund numeric[]; pct numeric;
  left_n int; from_unit text; grp text; first_of_group boolean;
  removed_ms bigint; e jsonb;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into v from private.villages
   where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if p_index is null or p_index < 0
     or p_index >= jsonb_array_length(coalesce(v.data->'trainQ','[]'::jsonb)) then
    raise exception 'item da fila inválido';
  end if;
  q := v.data->'trainQ'->p_index;
  left_n := coalesce((q->>'left')::int,0);
  grp := case when q->>'unit' = 'emissario' then 'academia' else 'barracks' end;
  first_of_group := not exists (
    select 1 from jsonb_array_elements(v.data->'trainQ')
           with ordinality as y(x, ord)
     where ord - 1 < p_index
       and (case when x->>'unit' = 'emissario'
                 then 'academia' else 'barracks' end) = grp);
  pct := case when first_of_group
               and (q->>'next')::bigint
                   - ((q->>'per')::numeric * 1000)::bigint
                   <= private.now_ms()
              then 0.5 else 0.9 end;
  if q ? 'cost' then
    unit_cost := array[(q->'cost'->>0)::numeric,(q->'cost'->>1)::numeric,
                       (q->'cost'->>2)::numeric];
  else
    unit_cost := array[
      coalesce((private.units()->(q->>'unit')->'cost'->>0)::numeric,0),
      coalesce((private.units()->(q->>'unit')->'cost'->>1)::numeric,0),
      coalesce((private.units()->(q->>'unit')->'cost'->>2)::numeric,0)];
  end if;
  refund := array[floor(unit_cost[1]*left_n*pct),
                  floor(unit_cost[2]*left_n*pct),
                  floor(unit_cost[3]*left_n*pct)];
  -- ninjas sacrificados voltam (promoção 1-pra-1)
  from_unit := q->>'from';
  if from_unit is null then
    from_unit := case
      when q->>'unit' ~ '^chunin_(fogo|agua|terra|raio|vento)(_(sha|bya))?$'
        then 'genin'
      when q->>'unit' ~ '^jonin_(tai|nin|gen)_(fogo|agua|terra|raio|vento)(_(sha|bya))?$'
        then 'chunin_' || split_part(q->>'unit','_',3)
             || case when split_part(q->>'unit','_',4) in ('sha','bya')
                     then '_' || split_part(q->>'unit','_',4) else '' end
      else null end;  -- anbu antigo sem 'from': origem desconhecida
  end if;
  removed_ms := greatest(0,
    ((q->>'next')::bigint - private.now_ms())
    + ((greatest(left_n,1) - 1) * (q->>'per')::numeric * 1000)::bigint);
  for e in select value from jsonb_array_elements(v.data->'trainQ') loop
    if i <> p_index then
      if i > p_index
         and (case when e->>'unit' = 'emissario'
                   then 'academia' else 'barracks' end) = grp then
        e := jsonb_set(e, '{next}',
               to_jsonb(greatest(
                 private.now_ms() + ((e->>'per')::numeric*1000)::bigint,
                 (e->>'next')::bigint - removed_ms)));
      end if;
      newq := newq || jsonb_build_array(e);
    end if;
    i := i + 1;
  end loop;
  v.data := jsonb_set(v.data, '{trainQ}', newq);
  if from_unit is not null and left_n > 0 then
    v.data := jsonb_set(v.data, array['troops',from_unit],
      to_jsonb(coalesce((v.data->'troops'->>from_unit)::int,0) + left_n));
  end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>0)::numeric + refund[1]),
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>1)::numeric + refund[2]),
    least(private.cap(coalesce((v.data->'b'->>'warehouse')::int,0)),
          (v.data->'res'->>2)::numeric + refund[3])]));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'unit', q->>'unit',
    'cancelled', left_n, 'returned_from', from_unit,
    'refund_pct', pct * 100, 'refund', to_jsonb(refund));
end $$;
revoke all on function public.march_cancel(bigint),
  public.build_cancel(bigint,int), public.train_cancel(bigint,int)
  from public, anon;
grant execute on function public.march_cancel(bigint),
  public.build_cancel(bigint,int), public.train_cancel(bigint,int)
  to authenticated;

-- Esconderijo no padrão TW (auditoria: nível 10 protegia ~5.766,
-- TW protege 2.000): 150 × 1,33^(nível-1), nível 10 ≈ 1.950.
create or replace function private.hideout_protect(lvl int) returns numeric
language sql immutable as $$
  select case when coalesce(lvl,0) <= 0 then 0
              else floor(150 * power(1.33, lvl - 1)) end $$;
revoke all on function private.hideout_protect(int)
  from public, anon, authenticated;
