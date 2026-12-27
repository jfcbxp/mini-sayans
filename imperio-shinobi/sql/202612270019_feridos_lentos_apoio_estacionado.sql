-- 019: feridos voltam separados e lentos + apoio estacionado completo
--      + atacar a partir de tropas estacionadas.
-- Regras (João 2026-12-27):
--  * Feridos do atacante: marcha própria kind='wounded', DOBRO do tempo
--    da volta normal (carregados), destino = aldeia de origem (hospital).
--    Conquista: continuam ficando na aldeia conquistada (018).
--  * Apoio de jogador estaciona separado (private.stationed_troops),
--    segundo apoio do mesmo dono/origem SOMA no mesmo estacionamento,
--    defende e morre proporcional, OD conta, conquista devolve apoio
--    de terceiros, espionagem enxerga o estacionado.
--  * Ataque a partir do estacionado (march_from_stationed): marcha sai
--    da hospedeira com as tropas somadas; sobreviventes + saque voltam
--    para a aldeia de ORIGEM; feridos marcha lenta separada p/ origem.
--    Hokage estacionado pode ir junto (p_leader).
-- Idempotente: patches guardados; âncora dupla (corpo vivo compacto
-- pós-017/018 e corpo local 015+017+018). Âncora obrigatória que não
-- casa => exceção e NADA do bloco de patch é aplicado.

-- marcha de feridos é um kind novo
alter table private.marches drop constraint if exists marches_kind_check;
alter table private.marches add constraint marches_kind_check
  check (kind in ('attack','support','return','spy','wounded'));

create table if not exists private.stationed_troops(
  id bigint generated always as identity primary key,
  village_id bigint not null references private.villages(id) on delete cascade,
  owner uuid not null references private.players(user_id) on delete cascade,
  from_v bigint not null references private.villages(id) on delete cascade,
  troops jsonb not null default '{}'::jsonb,
  leader boolean not null default false,
  arrived_ms bigint not null default private.now_ms());
create index if not exists stationed_troops_village_idx
  on private.stationed_troops (village_id);
create index if not exists stationed_troops_owner_idx
  on private.stationed_troops (owner);
alter table private.stationed_troops enable row level security;
revoke all on private.stationed_troops from public, anon, authenticated;

-- ===== atacar a partir de tropas estacionadas =====
create or replace function public.march_from_stationed(
  p_stationed bigint, p_x int, p_y int, p_troops jsonb,
  p_leader boolean default false)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); st record; host record; target_id bigint;
  target_owner uuid; dist numeric; spd numeric; arrive bigint; k text;
  left_troops jsonb; speed numeric :=
    (select world_speed from private.game_config where id = 1);
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into st from private.stationed_troops
   where id = p_stationed and owner = uid for update;
  if not found then raise exception 'apoio estacionado não encontrado'; end if;
  select * into host from private.villages where id = st.village_id;
  target_id := private.ensure_abandoned(p_x, p_y);
  select id, owner into target_id, target_owner
    from private.villages where x = p_x and y = p_y;
  if target_id is null then raise exception 'alvo inválido'; end if;
  if target_id = host.id then raise exception 'não ataque a aldeia hospedeira'; end if;
  if target_owner = uid then raise exception 'não ataque a si mesmo'; end if;
  if p_troops is null or p_troops = '{}'::jsonb then
    raise exception 'escolha as tropas'; end if;
  left_troops := st.troops;
  for k in select jsonb_object_keys(p_troops) loop
    if coalesce((p_troops->>k)::int,0) <= 0
       or coalesce((st.troops->>k)::int,0) < (p_troops->>k)::int then
      raise exception 'tropas estacionadas insuficientes: %', k; end if;
    left_troops := jsonb_set(left_troops, array[k],
      to_jsonb((st.troops->>k)::int - (p_troops->>k)::int));
  end loop;
  if p_leader and not st.leader then
    raise exception 'Hokage não está estacionado aqui'; end if;
  dist := sqrt(power(p_x - host.x,2) + power(p_y - host.y,2));
  select max((private.units()->key->>'spd')::numeric) into spd
    from jsonb_object_keys(p_troops) as key where (p_troops->>key)::int > 0;
  arrive := private.now_ms()
    + (dist * coalesce(spd,10) * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops,
                              depart_ms, arrive_ms, meta)
  values (uid, host.id, target_id, 'attack', p_troops,
          private.now_ms(), arrive,
          jsonb_build_object('leader', coalesce(p_leader,false),
            'stationed_attack', true, 'home_v', st.from_v,
            'host_v', host.id));
  if p_leader then
    update private.leaders set status = 'marching'
     where owner = uid and alive and status = 'supporting'
       and at_v = host.id;
  end if;
  if coalesce((select sum(value::int) from jsonb_each_text(left_troops)),0) <= 0
     and not (st.leader and not coalesce(p_leader,false)) then
    delete from private.stationed_troops where id = st.id;
  else
    update private.stationed_troops
       set troops = left_troops,
           leader = st.leader and not coalesce(p_leader,false)
     where id = st.id;
  end if;
  if target_owner is not null then
    perform private.notify(target_owner, 'attack_incoming',
      '⚔️ Ataque a caminho',
      'Ataque a caminho de ' || host.name || ' (' || host.x || '|'
      || host.y || ').');
  end if;
  return jsonb_build_object('ok', true, 'arrive_ms', arrive);
end $$;
revoke all on function public.march_from_stationed(bigint,int,int,jsonb,boolean)
  from public, anon;
grant execute on function public.march_from_stationed(bigint,int,int,jsonb,boolean)
  to authenticated;

-- ===== população: marcha de feridos conta na origem =====
create or replace function private.pop_used(p_village bigint, d jsonb)
returns int language plpgsql stable as $$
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
                or (to_v = p_village and kind in ('return','wounded'))) loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  for m in select troops from private.stationed_troops
            where from_v = p_village loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  return total;
end $$;
revoke all on function private.pop_used(bigint,jsonb)
  from public, anon, authenticated;

-- ===== patches no process_due_events =====
do $$
declare def text; a text; r text; live_compact boolean;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '019: process_due_events não existe'; end if;
  if position('wounded_march' in def) > 0 then
    raise notice '019: já aplicado'; return; end if;
  live_compact := position('pstationed_total' in def) = 0;

  -- variáveis novas
  a := 'atk_wounded jsonb;';
  if position(a in def) = 0 then raise exception '019 anchor vars'; end if;
  def := replace(def, a, a ||
    ' st_before jsonb; st_total int; st_surv_total int;'
    || ' pst2 record; st_surv2 jsonb; home_v19 bigint; wounded_march boolean;');

  if live_compact then
    -- (1) apoio de jogador estaciona separado e soma
    a := $x$elsif m.kind = 'support' then for k in select jsonb_object_keys(troops) loop tv.data := jsonb_set(tv.data, array['troops',k], to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int)); end loop;$x$;
    if position(a in def) = 0 then raise exception '019 anchor support-arrival'; end if;
    r := $x$elsif m.kind = 'support' then
      select * into pst2 from private.stationed_troops
       where village_id = tv.id and owner = m.owner and from_v = m.from_v
       for update;
      if found then
        st_surv2 := pst2.troops;
        for k in select jsonb_object_keys(troops) loop
          st_surv2 := jsonb_set(st_surv2, array[k],
            to_jsonb(coalesce((st_surv2->>k)::int,0) + (troops->>k)::int));
        end loop;
        update private.stationed_troops
           set troops = st_surv2,
               leader = leader or coalesce((m.meta->>'leader')::boolean,false)
         where id = pst2.id;
      else
        insert into private.stationed_troops(village_id, owner, from_v, troops, leader)
        values (tv.id, m.owner, m.from_v, troops,
                coalesce((m.meta->>'leader')::boolean,false));
      end if;
      perform private.report(tv.owner, 'Apoio chegou',
        'Reforços de ' || fv.name || ' (' || fv.x || '|' || fv.y
        || ') estacionaram em ' || tv.name || ': ' || troops::text || '.');
      if tv.owner is distinct from m.owner then
        perform private.report(m.owner, 'Apoio estacionado',
          'Suas tropas de ' || fv.name || ' estacionaram em ' || tv.name
          || ' (' || tv.x || '|' || tv.y || '). Recolha ou ataque a partir '
          || 'delas na tela Aldeia.');
      end if;$x$;
    def := replace(def, a, r);

    -- (2) defesa do estacionado entra no d_raw
    a := $x$for k in select jsonb_object_keys(tv.data->'troops') loop for i in 1..3 loop d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int * private.def_factor(k, i); end loop; end loop;$x$;
    if position(a in def) = 0 then raise exception '019 anchor stationed-def'; end if;
    r := a || $x$
      st_before := coalesce((select jsonb_object_agg(key, tot) from
        (select e.key, sum(e.value::int) as tot
           from private.stationed_troops st, jsonb_each_text(st.troops) e
          where st.village_id = tv.id group by e.key) s), '{}'::jsonb);
      st_total := coalesce((select sum(value::int)
        from jsonb_each_text(st_before)),0);
      for k in select jsonb_object_keys(st_before) loop
        for i in 1..3 loop
          d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10)
            * (st_before->>k)::int * private.def_factor(k, i);
        end loop;
      end loop;$x$;
    def := replace(def, a, r);

    -- (3) mortes proporcionais do estacionado + OD, antes dos feridos do defensor
    a := $x$def_wounded := '{}'::jsonb;$x$;
    if position(a in def) = 0 then raise exception '019 anchor stationed-deaths'; end if;
    r := $x$st_surv_total := 0;
      for pst2 in select * from private.stationed_troops
                   where village_id = tv.id for update loop
        st_surv2 := '{}'::jsonb;
        for k in select jsonb_object_keys(pst2.troops) loop
          wsum := share_f[1]*private.def_factor(k,1)
                + share_f[2]*private.def_factor(k,2)
                + share_f[3]*private.def_factor(k,3);
          unit_loss := case when wsum > 0 then
            (share_f[1]*private.def_factor(k,1)*dlf[1]
             + share_f[2]*private.def_factor(k,2)*dlf[2]
             + share_f[3]*private.def_factor(k,3)*dlf[3]) / wsum
            else def_loss end;
          surv_n := floor((pst2.troops->>k)::int * (1 - unit_loss))::int;
          if surv_n > 0 then
            st_surv2 := jsonb_set(st_surv2, array[k], to_jsonb(surv_n));
          end if;
          st_surv_total := st_surv_total + surv_n;
        end loop;
        if st_surv2 = '{}'::jsonb and not pst2.leader then
          delete from private.stationed_troops where id = pst2.id;
        else
          update private.stationed_troops set troops = st_surv2
           where id = pst2.id;
        end if;
        if pst2.owner is distinct from old_owner
           and pst2.owner is distinct from m.owner then
          perform private.report(pst2.owner, 'Apoio em batalha',
            'Seu apoio estacionado em ' || tv.name || ' (' || tv.x || '|'
            || tv.y || ') lutou: ' || pst2.troops::text || ' → '
            || st_surv2::text || ' sobrevivente(s) estacionado(s).');
        end if;
      end loop;
      if m.owner is not null then
        update private.players
           set od_atk = od_atk + greatest(0,
             (own_total - coalesce((select sum(value::int)
                from jsonb_each_text(tv.data->'troops')),0))
             + (support_total - support_survivors)
             + (coalesce(st_total,0) - st_surv_total))
         where user_id = m.owner;
      end if;
      if old_owner is not null then
        update private.players
           set od_def = od_def + greatest(0,
             coalesce((select sum(value::int) from jsonb_each_text(troops)),0)
             - coalesce((select sum(value::int)
                from jsonb_each_text(survivors)),0))
         where user_id = old_owner;
      end if;
      $x$ || a;
    def := replace(def, a, r);

    -- (4) relatório: total do defensor inclui estacionado
    a := $x$'total', own_total + support_total, 'wounded',$x$;
    if position(a in def) > 0 then
      def := replace(def, a,
        $x$'total', own_total + support_total + coalesce(st_total,0), 'stationed_total', coalesce(st_total,0), 'stationed_survivors', coalesce(st_surv_total,0), 'wounded',$x$);
    end if;

    -- (5) espionagem enxerga estacionado (opcional)
    a := $x$' — Tropas em casa: ' || (tv.data->'troops')::text$x$;
    if position(a in def) > 0 then
      def := replace(def, a, a || $x$
            || coalesce((select ' · Apoio estacionado: ' ||
                   string_agg(coalesce((select name from private.players
                                          where user_id = st.owner),'?')
                              || ' ' || st.troops::text
                              || case when st.leader then ' +HOKAGE' else '' end,
                              '; ')
                   from private.stationed_troops st
                  where st.village_id = tv.id), '')$x$);
    end if;
  end if;

  -- (6) chegada da marcha de feridos
  a := $x$elsif m.kind = 'spy' then$x$;
  if position(a in def) = 0 then raise exception '019 anchor wounded-arrival'; end if;
  r := $x$elsif m.kind = 'wounded' then
      wres := private.wounded_enqueue(tv.data, troops);
      tv.data := wres->'data';
      perform private.report(m.owner, '✚ Feridos chegaram',
        'Os feridos chegaram a ' || tv.name || ' (' || tv.x || '|' || tv.y
        || ') e entraram no Hospital Shinobi: ' || troops::text || '.');
    $x$ || a;
  def := replace(def, a, r);

  -- (7) feridos separados/lentos + retorno p/ origem + conquista devolve apoio
  -- variante compacta (vivo)
  a := $x$if conquered and coalesce(atk_wounded,'{}'::jsonb)<>'{}'::jsonb then wres:=private.wounded_enqueue(tv.data,atk_wounded); tv.data:=wres->'data'; end if; if not conquered and (atk_leader_back or exists (select 1 from jsonb_each_text(survivors) where value::int > 0) or coalesce(atk_wounded,'{}'::jsonb)<>'{}'::jsonb) then$x$;
  if position(a in def) > 0 then
    r := $x$home_v19 := coalesce((m.meta->>'home_v')::bigint, m.from_v);
      if conquered then
        if coalesce(atk_wounded,'{}'::jsonb)<>'{}'::jsonb then
          wres:=private.wounded_enqueue(tv.data,atk_wounded);
          tv.data:=wres->'data';
        end if;
        for pst2 in select * from private.stationed_troops
                     where village_id = tv.id
                       and owner is distinct from m.owner for update loop
          delete from private.stationed_troops where id = pst2.id;
          dist := sqrt(power(tv.x-(select x from private.villages where id=pst2.from_v),2)
                     + power(tv.y-(select y from private.villages where id=pst2.from_v),2));
          select max((private.units()->key->>'spd')::numeric) into spd
            from jsonb_object_keys(pst2.troops) as key
           where (pst2.troops->>key)::int > 0;
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
          values (pst2.owner, tv.id, pst2.from_v, 'return', pst2.troops,
                  private.now_ms(),
                  private.now_ms() + (dist*coalesce(spd,10)*60000/speed)::bigint,
                  jsonb_build_object('leader', pst2.leader,
                    'conquest_return', true, 'stationed_return', true));
          if pst2.leader then
            update private.leaders set status='marching'
             where owner=pst2.owner and alive and status='supporting'
               and at_v=tv.id;
          end if;
          perform private.notify(pst2.owner,'support',
            'Apoio devolvido — aldeia conquistada',
            tv.name||' foi conquistada; seu apoio está voltando para casa.');
        end loop;
      end if;
      if not conquered and coalesce(atk_wounded,'{}'::jsonb)<>'{}'::jsonb then
        insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
        values (m.owner, m.to_v, home_v19, 'wounded', atk_wounded,
                private.now_ms(),
                private.now_ms() + (dist*coalesce(spd,10)*120000/speed)::bigint,
                jsonb_build_object('wounded_march', true));
      end if;
      if not conquered and (atk_leader_back or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)) then$x$;
    def := replace(def, a, r);
    a := $x$values (m.owner, m.to_v, m.from_v, 'return',$x$;
    if position(a in def) = 0 then raise exception '019 anchor return-home'; end if;
    def := replace(def, a, $x$values (m.owner, m.to_v, home_v19, 'return',$x$);
    a := $x$jsonb_build_object('leader', atk_leader_back, 'wounded', coalesce(atk_wounded,'{}'::jsonb)))$x$;
    if position(a in def) > 0 then
      def := replace(def, a, $x$jsonb_build_object('leader', atk_leader_back))$x$);
    end if;
  else
    -- variante local 015+018 (multilinha)
    a := $x$      if conquered and coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb then
        wres := private.wounded_enqueue(tv.data, atk_wounded);
        tv.data := wres->'data';
      end if;
      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)
         or coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb) then$x$;
    if position(a in def) = 0 then raise exception '019 anchor wounded-separate'; end if;
    r := $x$      home_v19 := coalesce((m.meta->>'home_v')::bigint, m.from_v);
      if conquered and coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb then
        wres := private.wounded_enqueue(tv.data, atk_wounded);
        tv.data := wres->'data';
      end if;
      if not conquered and coalesce(atk_wounded,'{}'::jsonb) <> '{}'::jsonb then
        insert into private.marches(owner, from_v, to_v, kind, troops,
                                    depart_ms, arrive_ms, meta)
        values (m.owner, m.to_v, home_v19, 'wounded', atk_wounded,
                private.now_ms(),
                private.now_ms()
                  + (dist * coalesce(spd,10) * 120000 / speed)::bigint,
                jsonb_build_object('wounded_march', true));
      end if;
      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)) then$x$;
    def := replace(def, a, r);
    a := $x$        values (m.owner, m.to_v, m.from_v, 'return',$x$;
    if position(a in def) = 0 then raise exception '019 anchor return-home-local'; end if;
    def := replace(def, a, $x$        values (m.owner, m.to_v, home_v19, 'return',$x$);
    a := $x$          jsonb_build_object('leader', atk_leader_back,
            'wounded', coalesce(atk_wounded,'{}'::jsonb)));$x$;
    if position(a in def) > 0 then
      def := replace(def, a,
        $x$          jsonb_build_object('leader', atk_leader_back));$x$);
    end if;
  end if;

  execute def;
  raise notice '019: patches aplicados (compacto=%)', live_compact;
end $$;

-- get_state: garante a chave 'stationed' (painel) se ainda não existir
do $$
declare def text; a text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null or position('''stationed''' in def) > 0 then return; end if;
  a := $x$'population',$x$;
  if position(a in def) = 0 then
    raise notice '019: get_state sem âncora population — stationed não injetado';
    return; end if;
  def := replace(def, a, $x$'stationed', coalesce((select jsonb_agg(jsonb_build_object(
        'id', st.id, 'village_id', st.village_id, 'from_v', st.from_v,
        'troops', st.troops, 'leader', st.leader,
        'owner_name', (select name from private.players where user_id = st.owner),
        'mine', st.owner = uid, 'host_mine', hv.owner = uid,
        'host_name', hv.name, 'host_x', hv.x, 'host_y', hv.y,
        'from_name', fv.name, 'from_x', fv.x, 'from_y', fv.y,
        'arrived_ms', st.arrived_ms) order by st.id)
      from private.stationed_troops st
      join private.villages hv on hv.id = st.village_id
      join private.villages fv on fv.id = st.from_v
     where st.owner = uid or hv.owner = uid), '[]'::jsonb),
    'population',$x$);
  execute def;
end $$;
