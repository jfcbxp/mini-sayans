-- Império Shinobi — migração 026: conquista com moedas/limite de
-- emissários + dano de muralha + OD ponderado + relíquia do martelo
-- Auditoria 2026-12-27: conquista sem moedas/limite; muralha nunca
-- cai; OD conta unidades cruas; relíquia martelo_cerco morta.
--
-- MOEDAS (freio da conquista, estilo TW adaptado à economia daqui):
-- cunhar na Academia (nível >= 1) com custo PROGRESSIVO por moeda já
-- cunhada: base 5000/6000/5000 × (1 + moedas do jogador). Limite de
-- Emissários vivos+na fila+em marcha = 1 + moedas. O primeiro
-- Emissário continua livre (não quebra quem já joga); cada um além
-- exige uma moeda. Custo de construir a Academia também já é
-- progressivo mais íngreme (growth 1,32 na 025). Requisito da
-- Academia NÃO sobe p/ padrão TW (Torre 20/Ferreiro 20/Mercado 10):
-- travaria quem já construiu; o freio é a moeda (decisão documentada).
-- MURALHA: vitória derruba níveis conforme a razão atk/def:
-- floor((razão-1)×3), teto = nível atual. Hokage atacante com
-- martelo_cerco derruba +1 nível (relíquia funcional); Hokage
-- defensor com selo_muralha protege 1 nível. Sem cerco/cavalaria
-- (excluídos pelo João): dano é da batalha vencida, não de aríete.
-- battle.wall = antes, battle.wall_after/wall_lost novos.
-- OD PONDERADO por unidade morta: Genin 1, Chunin 2, ANBU 3,
-- Jonin 5, Emissário 10, Sannin 25 (variantes de olho/legadas pelo
-- posto). ODA continua incluindo abandonada (decisão anterior).
-- battle.od {atk_gain, def_gain} entra no relatório.
-- Patches guardados/idempotentes, falha fechado nomeando a âncora.

alter table private.players
  add column if not exists coins int not null default 0;

create or replace function private.emissary_count(p_uid uuid)
returns int language sql stable security definer
set search_path = private, public as $$
  select coalesce((select sum(coalesce((v.data->'troops'->>'emissario')::int,0))
                     from private.villages v where v.owner = p_uid),0)::int
       + coalesce((select sum(coalesce((m.troops->>'emissario')::int,0))
                     from private.marches m
                    where m.owner = p_uid and not m.done),0)::int
       + coalesce((select sum(coalesce((q->>'left')::int,0))
                     from private.villages v,
                          jsonb_array_elements(
                            coalesce(v.data->'trainQ','[]'::jsonb)) q
                    where v.owner = p_uid and q->>'unit' = 'emissario'),0)::int
       + coalesce((select sum(coalesce((st.troops->>'emissario')::int,0))
                     from private.stationed_troops st
                    where st.owner = p_uid),0)::int $$;
create or replace function private.emissary_cap(p_uid uuid)
returns int language sql stable security definer
set search_path = private, public as $$
  select 1 + coalesce((select coins from private.players
                        where user_id = p_uid),0) $$;
create or replace function private.emissary_cap_guard(
  p_uid uuid, p_unit text, p_qty int)
returns void language plpgsql security definer
set search_path = private, public as $$
begin
  if p_unit = 'emissario'
     and private.emissary_count(p_uid) + p_qty
         > private.emissary_cap(p_uid) then
    raise exception 'limite de Emissários: você tem % de % (1 + moedas cunhadas). Cunhe uma moeda na Academia (mint_coin) p/ liberar outro',
      private.emissary_count(p_uid), private.emissary_cap(p_uid);
  end if;
end $$;
create or replace function private.coin_cost(p_coins int)
returns numeric[] language sql immutable as $$
  select array[5000*(1+p_coins), 6000*(1+p_coins), 5000*(1+p_coins)]::numeric[] $$;
revoke all on function private.emissary_count(uuid),
  private.emissary_cap(uuid), private.emissary_cap_guard(uuid,text,int),
  private.coin_cost(int)
  from public, anon, authenticated;

create or replace function public.mint_coin(
  p_village bigint, p_qty int default 1)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; i int; cost numeric[];
  total numeric[] := array[0,0,0]::numeric[]; coins_now int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 10 then
    raise exception 'cunhe de 1 a 10 moedas por vez';
  end if;
  perform private.process_due_events();
  select * into v from private.villages
   where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if coalesce((v.data->'b'->>'academia')::int,0) < 1 then
    raise exception 'requer Academia Ninja nível 1 p/ cunhar moedas';
  end if;
  select coins into coins_now from private.players
   where user_id = uid for update;
  for i in 0..p_qty-1 loop
    cost := private.coin_cost(coins_now + i);
    total := array[total[1]+cost[1], total[2]+cost[2], total[3]+cost[3]];
  end loop;
  if (v.data->'res'->>0)::numeric < total[1]
     or (v.data->'res'->>1)::numeric < total[2]
     or (v.data->'res'->>2)::numeric < total[3] then
    raise exception 'recursos insuficientes: % moeda(s) custam %/%/%',
      p_qty, total[1], total[2], total[3];
  end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric - total[1],
    (v.data->'res'->>1)::numeric - total[2],
    (v.data->'res'->>2)::numeric - total[3]]));
  update private.villages set data = v.data where id = v.id;
  update private.players set coins = coins + p_qty where user_id = uid
    returning coins into coins_now;
  return jsonb_build_object('ok', true, 'coins', coins_now,
    'emissary_cap', 1 + coins_now,
    'emissaries', private.emissary_count(uid),
    'next_coin_cost', to_jsonb(private.coin_cost(coins_now)));
end $$;
revoke all on function public.mint_coin(bigint,int) from public, anon;
grant execute on function public.mint_coin(bigint,int) to authenticated;

-- OD ponderado
create or replace function private.od_weight(k text) returns int
language sql immutable as $$ select case
  when k like 'sannin%' then 25
  when k = 'emissario' then 10
  when k like 'jonin%' then 5
  when k = 'anbu' then 3
  when k like 'chunin%' then 2
  else 1 end $$;
create or replace function private.od_gain(before_t jsonb, after_t jsonb)
returns int language sql immutable as $$
  select coalesce(sum(private.od_weight(e.key)
    * greatest(0, e.value::int
        - coalesce((after_t->>e.key)::int,0))),0)::int
    from jsonb_each_text(coalesce(before_t,'{}'::jsonb)) e
   where e.value ~ '^-?[0-9]+$' $$;
revoke all on function private.od_weight(text),
  private.od_gain(jsonb,jsonb) from public, anon, authenticated;

-- ===== patches: train (limite) + get_state (moedas) + process =====
do $$
declare def text; a text; compact boolean;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'train';
  if def is null then raise exception '026 anchor train: não existe'; end if;
  if position('emissary_cap_guard' in def) = 0 then
    a := 'raise exception ''só Genin e Emissário treinam direto — promova 1 pra 1''; end if;';
    if position(a in def) = 0 then
      raise exception '026 anchor train-emissary: %', a;
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10)
      || '  perform private.emissary_cap_guard(uid, p_unit, p_qty); -- 026'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '026: train com limite de emissários';
  else raise notice '026: train já tem limite'; end if;

  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '026 anchor get_state: não existe'; end if;
  if position('''coins''' in def) = 0 then
    a := '''population'',';
    if position(a in def) = 0 then
      raise exception '026 anchor get_state-population: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || '''coins'', coalesce((select coins from private.players '
      || 'where user_id = uid),0), '
      || '''emissary_cap'', private.emissary_cap(uid), '
      || '''emissaries'', private.emissary_count(uid), '
      || substring(def from position(a in def));
    execute def;
    raise notice '026: get_state expõe moedas';
  else raise notice '026: get_state já expõe moedas'; end if;

  -- process: muralha + OD ponderado
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '026 anchor process: não existe'; end if;
  if position('wall_lost' in def) > 0 then
    raise notice '026: process já patchado (muralha+OD)';
    return;
  end if;
  compact := position('pstationed_total' in def) = 0;

  a := 'atk_wounded jsonb;';
  if position(a in def) = 0 then
    raise exception '026 anchor process-vars: atk_wounded jsonb; (018)';
  end if;
  def := replace(def, a,
    a || ' wall_before int; wall_lost int; def_before_od jsonb;');

  if compact then
    -- snapshot da composição defensora p/ OD ponderado
    a := $x$      st_before := coalesce((select jsonb_object_agg(key, tot) from
        (select e.key, sum(e.value::int) as tot
           from private.stationed_troops st, jsonb_each_text(st.troops) e
          where st.village_id = tv.id group by e.key) s), '{}'::jsonb);$x$;
    if position(a in def) = 0 then
      raise exception '026 anchor od-snapshot-compact: st_before := coalesce((select jsonb_object_agg...';
    end if;
    def := replace(def, a, a || chr(10)
      || '      def_before_od := private.merge_troops(tv.data->''troops'', st_before); -- 026');
    a := $x$        update private.players
           set od_atk = od_atk + greatest(0,
             (own_total - coalesce((select sum(value::int)
                from jsonb_each_text(tv.data->'troops')),0))
             + (support_total - support_survivors)
             + (coalesce(st_total,0) - st_surv_total))
         where user_id = m.owner;$x$;
    if position(a in def) = 0 then
      raise exception '026 anchor od-atk-compact: update private.players set od_atk (019)';
    end if;
    def := replace(def, a, $x$        update private.players
           set od_atk = od_atk
             + private.od_gain(def_before_od,
                 private.merge_troops(tv.data->'troops',
                   coalesce((select jsonb_object_agg(key, tot) from
                     (select e.key, sum(e.value::int) as tot
                        from private.stationed_troops st,
                             jsonb_each_text(st.troops) e
                       where st.village_id = tv.id group by e.key) s),
                     '{}'::jsonb)))
             + greatest(0, support_total - support_survivors)
         where user_id = m.owner;$x$);
    a := $x$        update private.players
           set od_def = od_def + greatest(0,
             coalesce((select sum(value::int) from jsonb_each_text(troops)),0)
             - coalesce((select sum(value::int)
                from jsonb_each_text(survivors)),0))
         where user_id = old_owner;$x$;
    if position(a in def) = 0 then
      raise exception '026 anchor od-def-compact: update private.players set od_def (019)';
    end if;
    def := replace(def, a, $x$        update private.players
           set od_def = od_def + private.od_gain(troops, survivors)
         where user_id = old_owner;$x$);
  else
    a := $x$      od_atk_gain := greatest(0, (own_total - def_surv_n)
        + (support_total - support_survivors)
        + (pstationed_total - pstationed_survivors));
      od_def_gain := greatest(0, atk_total_n - atk_surv_n);$x$;
    if position(a in def) = 0 then
      raise exception '026 anchor od-local: od_atk_gain := greatest(0, (own_total - def_surv_n)...';
    end if;
    def := replace(def, a, $x$      -- 026: OD ponderado por posto
      od_atk_gain := private.od_gain(def_troops_before, def_all_surv)
        + greatest(0, support_total - support_survivors);
      od_def_gain := private.od_gain(troops, survivors);$x$);
  end if;

  -- dano de muralha logo antes de montar o battle json
  a := 'battle := jsonb_build_object(';
  if position(a in def) = 0 then
    raise exception '026 anchor wall-battle: %', a;
  end if;
  def := substring(def from 1 for position(a in def) - 1)
    || $x$-- 026: dano de muralha em vitória (+martelo, -selo)
      wall_before := coalesce((tv.data->'b'->>'wall')::int,0);
      wall_lost := 0;
      if win and not retreat and wall_before > 0 then
        wall_lost := floor(greatest(0, atk / greatest(def,1) - 1) * 3)::int;
        if atk_leader.owner is not null and not atk_leader_fell
           and atk_leader.relic = 'martelo_cerco' then
          wall_lost := wall_lost + 1;
        end if;
        if def_leader.owner is not null and not def_leader_fell
           and def_leader.relic = 'selo_muralha' then
          wall_lost := greatest(0, wall_lost - 1);
        end if;
        wall_lost := least(wall_before, wall_lost);
        if wall_lost > 0 then
          tv.data := jsonb_set(tv.data, '{b,wall}',
            to_jsonb(wall_before - wall_lost));
          combat_note := combat_note || ' 🧱 Muralha derrubada: nível '
            || wall_before || ' → ' || (wall_before - wall_lost) || '.';
        end if;
      end if;
      $x$
    || substring(def from position(a in def));

  a := '''wall'', (tv.data->''b''->>''wall'')::int,';
  if position(a in def) = 0 then
    a := '''wall'',(tv.data->''b''->>''wall'')::int,';
  end if;
  if position(a in def) = 0 then
    raise exception '026 anchor wall-json: ''wall'', (tv.data->''b''->>''wall'')::int,';
  end if;
  def := replace(def, a,
    '''wall'', wall_before, ''wall_after'', wall_before - wall_lost, '
    || '''wall_lost'', wall_lost,');

  -- battle.od no relatório
  a := '''fronts'', fronts_json,';
  if position(a in def) = 0 then
    a := '''fronts'',fronts_json,';
  end if;
  if position(a in def) = 0 then
    raise exception '026 anchor od-json: ''fronts'', fronts_json,';
  end if;
  if compact then
    def := replace(def, a, a
      || ' ''od'', jsonb_build_object(''atk_gain'', '
      || 'private.od_gain(def_before_od, private.merge_troops('
      || 'tv.data->''troops'', coalesce((select jsonb_object_agg(key, tot) '
      || 'from (select e.key, sum(e.value::int) as tot '
      || 'from private.stationed_troops st, jsonb_each_text(st.troops) e '
      || 'where st.village_id = tv.id group by e.key) s), ''{}''::jsonb))) '
      || '+ greatest(0, support_total - support_survivors), '
      || '''def_gain'', private.od_gain(troops, battle_survivors)),');
  else
    def := replace(def, a, a
      || ' ''od'', jsonb_build_object(''atk_gain'', od_atk_gain, '
      || '''def_gain'', od_def_gain),');
  end if;

  execute def;
  raise notice '026: process patchado (compacto=%)', compact;
end $$;

-- ===== simulador de batalha no servidor (auditoria: simulador só
-- existia no cliente e divergia — fuso, elemento de aldeia, Hokage
-- fixo). Determinístico: sorte=1, moral/nite como parâmetros,
-- elemento POR TROPA (023), frentes/defesa/muralha iguais ao process.
-- Não grava nada. Hokage entra como buff/poder opcionais.
create or replace function public.simulate_battle(
  p_atk jsonb, p_def jsonb, p_wall int default 0,
  p_night boolean default false, p_morale numeric default 1,
  p_atk_leader_buff numeric default 0, p_def_leader_buff numeric default 0)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare a_f numeric[] := array[0,0,0]::numeric[];
  d_raw numeric[] := array[0,0,0]::numeric[];
  d_f numeric[] := array[0,0,0]::numeric[];
  share_f numeric[] := array[0,0,0]::numeric[];
  alf numeric[] := array[0,0,0]::numeric[];
  dlf numeric[] := array[0,0,0]::numeric[];
  k text; fi int; i int; atk numeric; def numeric; elem_f numeric;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  for k in select jsonb_object_keys(coalesce(p_atk,'{}'::jsonb)) loop
    fi := private.unit_front(k);
    if fi = 0 then
      for i in 1..3 loop
        a_f[i] := a_f[i] + coalesce((private.units()->k->>'atk')::numeric,0)
          * greatest(0,(p_atk->>k)::int) / 3.0;
      end loop;
    else
      a_f[fi] := a_f[fi] + coalesce((private.units()->k->>'atk')::numeric,0)
        * greatest(0,(p_atk->>k)::int);
    end if;
  end loop;
  for i in 1..3 loop
    d_raw[i] := 20 + 50 * greatest(0, coalesce(p_wall,0));
  end loop;
  for k in select jsonb_object_keys(coalesce(p_def,'{}'::jsonb)) loop
    for i in 1..3 loop
      d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10)
        * greatest(0,(p_def->>k)::int) * private.def_factor(k, i);
    end loop;
  end loop;
  elem_f := private.troops_element_factor(p_atk, p_def);
  for i in 1..3 loop
    a_f[i] := a_f[i] * (1 + coalesce(p_atk_leader_buff,0))
      * least(1, greatest(0.3, coalesce(p_morale,1))) * elem_f;
    d_raw[i] := d_raw[i] * (1 + coalesce(p_def_leader_buff,0))
      * power(1.037, greatest(0, coalesce(p_wall,0)))
      * case when coalesce(p_night,false) then 2 else 1 end;
  end loop;
  atk := a_f[1] + a_f[2] + a_f[3];
  for i in 1..3 loop
    share_f[i] := case when atk > 0 then a_f[i] / atk else 0 end;
    d_f[i] := share_f[i] * d_raw[i];
  end loop;
  def := d_f[1] + d_f[2] + d_f[3];
  for i in 1..3 loop
    if a_f[i] <= 0 then alf[i] := 0; dlf[i] := 0;
    elsif a_f[i] > d_f[i] then
      alf[i] := power(d_f[i] / a_f[i], 1.5); dlf[i] := 1;
    else
      alf[i] := 1; dlf[i] := power(a_f[i] / nullif(d_f[i],0), 1.5);
    end if;
  end loop;
  return jsonb_build_object(
    'win', atk > def, 'atk', round(atk), 'def', round(def),
    'element_factor', elem_f,
    'atk_loss_pct', round(100 * (share_f[1]*alf[1] + share_f[2]*alf[2]
                                  + share_f[3]*alf[3]), 1),
    'def_loss_pct', round(100 * (share_f[1]*dlf[1] + share_f[2]*dlf[2]
                                  + share_f[3]*dlf[3]), 1),
    'fronts', jsonb_build_object(
      'tai', jsonb_build_object('atk', round(a_f[1]), 'def', round(d_f[1])),
      'nin', jsonb_build_object('atk', round(a_f[2]), 'def', round(d_f[2])),
      'gen', jsonb_build_object('atk', round(a_f[3]), 'def', round(d_f[3]))),
    'note', 'determinístico (sorte=1); batalha real tem sorte ±25% e ordens ao vivo');
end $$;
revoke all on function public.simulate_battle(
  jsonb,jsonb,int,boolean,numeric,numeric,numeric) from public, anon;
grant execute on function public.simulate_battle(
  jsonb,jsonb,int,boolean,numeric,numeric,numeric) to authenticated;
