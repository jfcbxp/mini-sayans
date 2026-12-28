-- Império Shinobi — migração 036: Círculo de Chakra do Hokage (apoio à distância)
-- João 2026-12-27: Hokage em casa canaliza com ninjas do círculo e apoia
-- aldeia/tropa própria ou aliada; feixe viaja 1/6 do tempo de marcha,
-- domo no alvo, buff por especialidade × nível × círculo × distância.
-- Cor do feixe = especialidade (Ninjutsu = cor do elemento).
-- Idempotente. Backup antes de aplicar, como sempre.

create table if not exists private.hokage_supports (
  id bigint generated always as identity primary key,
  owner uuid not null references private.players(user_id),
  origin_v bigint not null references private.villages(id),
  target_kind text not null check (target_kind in ('village','march','stationed')),
  target_v bigint references private.villages(id),
  target_march bigint references private.marches(id),
  target_stationed bigint,
  circle jsonb not null default '{}'::jsonb,
  specialty text not null, element text not null,
  level int not null, power numeric not null,
  depart_ms bigint not null, arrive_ms bigint not null,
  expires_ms bigint not null, cooldown_until bigint,
  status text not null default 'active'
    check (status in ('active','cancelled','ended','broken')),
  created_ms bigint not null
);
create index if not exists hokage_supports_active_idx
  on private.hokage_supports (status, expires_ms);
alter table private.hokage_supports enable row level security;
revoke all on private.hokage_supports from public, anon, authenticated;

-- peso do círculo por patente (chaves reais de tropa)
create or replace function private.support_weight(circle jsonb)
returns numeric language sql immutable as $$
  select coalesce(sum(e.value::numeric * case
    when e.key = 'genin' then 1
    when e.key like 'chunin%' then 2.5
    when e.key like 'jonin%' then 6
    when e.key = 'anbu' then 4
    when e.key like 'sannin%' then 20
    else 0 end), 0)
  from jsonb_each_text(coalesce(circle,'{}'::jsonb)) e
  where e.value ~ '^[0-9]+$' $$;
revoke all on function private.support_weight(jsonb)
  from public, anon, authenticated;

-- potência = base(nível+chakra) × círculo × distância (proposta aprovada)
create or replace function private.support_power(
  p_level int, p_chakra int, p_weight numeric, p_dist numeric)
returns numeric language sql immutable as $$
  select (0.06 + 0.014 * (greatest(1,least(10,p_level)) - 1)
          + least(0.02, coalesce(p_chakra,0) * 0.0015))
       * (0.55 + 0.45 * (1 - exp(-greatest(0,p_weight) / 120.0)))
       * greatest(0.35, 1 - 0.012 * greatest(0, p_dist - 10)) $$;
revoke all on function private.support_power(int,int,numeric,numeric)
  from public, anon, authenticated;

-- devolve os ninjas do círculo à aldeia de origem e encerra
create or replace function private.support_finish(p_id bigint, p_status text)
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record; v record; k text; n int;
begin
  select * into s from private.hokage_supports
   where id = p_id and status = 'active' for update;
  if not found then return; end if;
  select * into v from private.villages where id = s.origin_v for update;
  if found then
    v.data := private.tick_data(v.data);
    for k, n in select key, value::int
                  from jsonb_each_text(s.circle) where value::int > 0 loop
      v.data := jsonb_set(v.data, array['troops', k],
        to_jsonb(coalesce((v.data->'troops'->>k)::int,0) + n));
    end loop;
    update private.villages set data = v.data where id = v.id;
  end if;
  update private.hokage_supports
     set status = p_status,
         cooldown_until = private.now_ms() + 2 * 3600 * 1000
   where id = p_id;
end $$;
revoke all on function private.support_finish(bigint,text)
  from public, anon, authenticated;

-- expira apoios vencidos (devolve círculo) — chamado em get_state/map/RPCs
create or replace function private.support_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare s record;
begin
  for s in select id from private.hokage_supports
            where status = 'active' and expires_ms <= private.now_ms() loop
    perform private.support_finish(s.id, 'ended');
  end loop;
end $$;
revoke all on function private.support_tick()
  from public, anon, authenticated;

-- apoio ativo (domo já fechado) sobre aldeia/marcha/estacionado
create or replace function private.support_active_for(
  p_kind text, p_v bigint, p_march bigint, p_stationed bigint)
returns private.hokage_supports language sql stable as $$
  select s from private.hokage_supports s
   where s.status = 'active'
     and s.arrive_ms <= private.now_ms()
     and s.expires_ms > private.now_ms()
     and ((p_kind = 'village' and s.target_kind = 'village'
           and s.target_v = p_v)
       or (p_kind = 'march' and s.target_kind = 'march'
           and s.target_march = p_march)
       or (p_kind = 'stationed' and s.target_kind in ('stationed','village')
           and (s.target_stationed = p_stationed or s.target_v = p_v)))
   order by s.power desc limit 1 $$;
revoke all on function private.support_active_for(text,bigint,bigint,bigint)
  from public, anon, authenticated;

create or replace function private.support_json(s private.hokage_supports)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'id', s.id, 'owner', s.owner,
    'owner_name', (select name from private.players where user_id = s.owner),
    'origin_v', s.origin_v,
    'origin_x', (select x from private.villages where id = s.origin_v),
    'origin_y', (select y from private.villages where id = s.origin_v),
    'origin_name', (select name from private.villages where id = s.origin_v),
    'target_kind', s.target_kind, 'target_v', s.target_v,
    'target_march', s.target_march, 'target_stationed', s.target_stationed,
    'target_x', case when s.target_kind = 'march' then
        (select tv.x from private.marches m
           join private.villages tv on tv.id = m.to_v
          where m.id = s.target_march)
      else (select x from private.villages where id = s.target_v) end,
    'target_y', case when s.target_kind = 'march' then
        (select tv.y from private.marches m
           join private.villages tv on tv.id = m.to_v
          where m.id = s.target_march)
      else (select y from private.villages where id = s.target_v) end,
    'target_name', case when s.target_kind = 'march' then 'tropa em marcha'
      else (select name from private.villages where id = s.target_v) end,
    'march_from_x', (select fv.x from private.marches m
       join private.villages fv on fv.id = m.from_v where m.id = s.target_march),
    'march_from_y', (select fv.y from private.marches m
       join private.villages fv on fv.id = m.from_v where m.id = s.target_march),
    'march_depart_ms', (select depart_ms from private.marches
       where id = s.target_march),
    'march_arrive_ms', (select arrive_ms from private.marches
       where id = s.target_march),
    'circle', s.circle, 'specialty', s.specialty, 'element', s.element,
    'level', s.level, 'power', s.power,
    'depart_ms', s.depart_ms, 'arrive_ms', s.arrive_ms,
    'expires_ms', s.expires_ms, 'status', s.status) $$;
revoke all on function private.support_json(private.hokage_supports)
  from public, anon, authenticated;

-- ativar: p_circle = {chave_tropa: qtd} tirado da aldeia de origem
create or replace function public.hokage_support_start(
  p_target_kind text, p_target_v bigint, p_target_march bigint,
  p_target_stationed bigint, p_circle jsonb)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); l record; ov record; tv record; m record;
  st record; now bigint := private.now_ms(); dist numeric; weight numeric;
  power_v numeric; range_max numeric; travel_ms bigint; dur_ms bigint;
  k text; n int; have int; tx numeric; ty numeric; frac numeric;
  target_owner uuid; sid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events(); perform private.leader_tick();
  perform private.support_tick();
  select * into l from private.leaders where owner = uid and alive for update;
  if not found then raise exception 'nenhum Hokage vivo'; end if;
  if l.status <> 'home' or l.at_v is distinct from l.home_v then
    raise exception 'Hokage precisa estar em casa para canalizar o Círculo de Chakra';
  end if;
  if exists (select 1 from private.hokage_supports
              where owner = uid and status = 'active') then
    raise exception 'Hokage já está canalizando um apoio à distância';
  end if;
  if exists (select 1 from private.hokage_supports
              where owner = uid
                and coalesce(cooldown_until,0) > now) then
    raise exception 'Círculo de Chakra em recarga (2h)';
  end if;
  select * into ov from private.villages where id = l.home_v and owner = uid
    for update;
  if not found then raise exception 'aldeia do Hokage inválida'; end if;
  ov.data := private.tick_data(ov.data);
  if coalesce((ov.data->'b'->>'monument')::int,0) < 1 then
    raise exception 'requer Monumento do Hokage nível 1';
  end if;
  -- alvo
  if p_target_kind = 'village' then
    select * into tv from private.villages where id = p_target_v;
    if not found or tv.owner is null then
      raise exception 'aldeia alvo inválida (só própria ou aliada)'; end if;
    if tv.id = ov.id then
      raise exception 'o domo já protege a própria casa: escolha outra aldeia ou tropa';
    end if;
    target_owner := tv.owner; tx := tv.x; ty := tv.y;
  elsif p_target_kind = 'march' then
    select mm.*, fv.x as fx, fv.y as fy, dv.x as dx, dv.y as dy
      into m from private.marches mm
      join private.villages fv on fv.id = mm.from_v
      join private.villages dv on dv.id = mm.to_v
     where mm.id = p_target_march and not mm.done;
    if not found then raise exception 'tropa em marcha inválida'; end if;
    target_owner := m.owner;
    frac := least(1, greatest(0,
      (now - m.depart_ms)::numeric / greatest(1, m.arrive_ms - m.depart_ms)));
    tx := m.fx + (m.dx - m.fx) * frac;
    ty := m.fy + (m.dy - m.fy) * frac;
  elsif p_target_kind = 'stationed' then
    select * into st from private.stationed_troops where id = p_target_stationed;
    if not found then raise exception 'tropa estacionada inválida'; end if;
    select * into tv from private.villages where id = st.village_id;
    target_owner := st.owner; tx := tv.x; ty := tv.y;
    p_target_v := tv.id;
  else
    raise exception 'tipo de alvo inválido';
  end if;
  -- próprio ou aliado (mesmo clã / diplomacia ally)
  if target_owner <> uid
     and not (private.my_clan(uid) is not null
              and private.my_clan(uid) = private.my_clan(target_owner))
     and not exists (select 1 from private.clan_diplomacy d
                      join private.clan_members cm
                        on cm.user_id = target_owner
                      join private.clans c on c.id = cm.clan_id
                     where d.clan_id = private.my_clan(uid)
                       and d.other_tag = c.tag and d.relation = 'ally') then
    raise exception 'só pode apoiar aldeia/tropa própria ou aliada';
  end if;
  dist := sqrt(power(tx - ov.x, 2) + power(ty - ov.y, 2));
  range_max := 20 + 5 * (l.level - 1);
  if dist > range_max then
    raise exception 'fora do alcance do Círculo: % campos (máx. % no nível %)',
      round(dist,1), range_max, l.level;
  end if;
  -- círculo: valida e retira da aldeia (ficam ocupados canalizando)
  weight := private.support_weight(p_circle);
  for k, n in select key, value::int from jsonb_each_text(
                coalesce(p_circle,'{}'::jsonb)) loop
    if n < 0 then raise exception 'quantidade inválida no círculo'; end if;
    if n = 0 then continue; end if;
    if k = 'emissario' then
      raise exception 'Emissário não entra no círculo'; end if;
    have := coalesce((ov.data->'troops'->>k)::int, 0);
    if have < n then
      raise exception 'ninjas insuficientes no círculo: % tem %', k, have;
    end if;
    ov.data := jsonb_set(ov.data, array['troops', k], to_jsonb(have - n));
  end loop;
  update private.villages set data = ov.data where id = ov.id;
  power_v := private.support_power(l.level,
    coalesce((l.attrs->>'chakra')::int,0), weight, dist);
  -- feixe viaja 1/6 da marcha: Genin 18min/campo -> 3min/campo, mín. 3min
  travel_ms := greatest(3 * 60 * 1000, round(dist * 3 * 60 * 1000)::bigint);
  dur_ms := round((60 + 15 * l.level
    + 60 * ((0.55 + 0.45 * (1 - exp(-weight / 120.0)) - 0.55) / 0.45))
    * 60 * 1000)::bigint;
  insert into private.hokage_supports(owner, origin_v, target_kind,
      target_v, target_march, target_stationed, circle, specialty,
      element, level, power, depart_ms, arrive_ms, expires_ms, created_ms)
    values (uid, ov.id, p_target_kind,
      case when p_target_kind = 'march' then null else p_target_v end,
      case when p_target_kind = 'march' then p_target_march end,
      case when p_target_kind = 'stationed' then p_target_stationed end,
      coalesce(p_circle,'{}'::jsonb), l.specialty, l.element, l.level,
      power_v, now, now + travel_ms, now + travel_ms + dur_ms, now)
    returning id into sid;
  if target_owner <> uid then
    perform private.notify(target_owner, 'leader',
      '🌀 Domo do Hokage a caminho',
      l.name || ' está canalizando o Círculo de Chakra para apoiar você (+'
      || round(power_v * 100, 1) || '%).');
  end if;
  return jsonb_build_object('ok', true, 'support',
    private.support_json((select s from private.hokage_supports s
                           where s.id = sid)));
end $$;

create or replace function public.hokage_support_cancel(p_id bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if not exists (select 1 from private.hokage_supports
                  where id = p_id and owner = uid and status = 'active') then
    raise exception 'apoio não encontrado'; end if;
  perform private.support_finish(p_id, 'cancelled');
  return jsonb_build_object('ok', true);
end $$;

revoke all on function
  public.hokage_support_start(text,bigint,bigint,bigint,jsonb),
  public.hokage_support_cancel(bigint) from public, anon;
grant execute on function
  public.hokage_support_start(text,bigint,bigint,bigint,jsonb),
  public.hokage_support_cancel(bigint) to authenticated;

-- ===== patches (falha fechado se âncora não casar; idempotente) =====
do $$
declare def text; n int;
begin
  -- get_state: support_tick + lista hokage_supports (meus + sobre mim/aliados)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '036: get_state não existe'; end if;
  if position('hokage_supports' in def) = 0 then
    def := replace(def, 'perform private.leader_tick();',
      'perform private.leader_tick(); perform private.support_tick();');
    def := replace(def, '''name'',p.name,''x'',vv.x,''y'',vv.y,''village'',vv.name,',
      '''id'',vv.id,''name'',p.name,''x'',vv.x,''y'',vv.y,''village'',vv.name,');
    def := replace(def, '''leader'', leader_obj,',
      '''hokage_supports'', coalesce((select jsonb_agg(private.support_json(s) order by s.id) from private.hokage_supports s where s.status = ''active''), ''[]''::jsonb), ''leader'', leader_obj,');
    if position('hokage_supports' in def) = 0
       or position('support_tick' in def) = 0 then
      raise exception '036 anchor get_state — nada aplicado'; end if;
    execute def;
  end if;

  -- map_around: feixes visíveis a todos (contra-jogo)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'map_around';
  if def is not null and position('hokage_supports' in def) = 0 then
    def := replace(def, 'perform private.process_due_events();',
      'perform private.process_due_events(); perform private.support_tick();');
    def := replace(def, 'select v.x, v.y, v.name, p.name as owner,',
      'select v.id, v.x, v.y, v.name, p.name as owner,');
    -- injeta no objeto final: procura a chave marches do retorno
    n := (select count(*) from regexp_matches(def, '''marches''', 'g'));
    if n >= 1 then
      def := regexp_replace(def, '(''marches'',\s*marches)',
        '''hokage_supports'', coalesce((select jsonb_agg(private.support_json(s) order by s.id) from private.hokage_supports s where s.status = ''active''), ''[]''::jsonb), \1');
    end if;
    if position('hokage_supports' in def) = 0 then
      raise notice '036: map_around sem âncora de retorno; feixe vem pelo get_state';
    else
      execute def;
    end if;
  end if;

  -- duelo: Hokage canalizando não duela
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'private' and p.proname = 'duel_ready';
  if def is not null and position('hokage_supports' in def) = 0 then
    def := regexp_replace(def, '(\$\$[\s\S]*?)(\$\$\s*;?\s*)$',
      '\1 and not exists (select 1 from private.hokage_supports hs where hs.owner = p_uid and hs.status = ''active'') \2');
    if position('hokage_supports' in def) > 0 then execute def; end if;
  end if;
end $$;

-- combate: buff do domo + quebra do círculo se a origem for atacada
do $$
declare def text; n int;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '036: process_due_events não existe'; end if;
  if position('support_active_for' in def) > 0 then
    raise notice '036: combate já aplicado'; return; end if;
  -- declara variáveis do apoio: âncora mult_w (existe no corpo
  -- canônico e no compacto vivo; a linha atk_elem/def_elem/night
  -- não casa verbatim no compacto)
  def := replace(def, 'mult_w numeric;',
    'mult_w numeric; sup_atk private.hokage_supports; sup_def private.hokage_supports; sup_note text;');
  if position('sup_atk private.hokage_supports' in def) = 0 then
    raise exception '036 anchor combate mult_w — nada aplicado'; end if;
  -- antes de fechar atk/def: aplica domo dos dois lados.
  -- Âncora por regex tolerante a espaçamento/quebras: no compacto
  -- vivo o trecho é uma linha só, sem a indentação do canônico.
  n := (select count(*) from regexp_matches(def,
    'atk\s*:=\s*a_f\[1\]\s*\+\s*a_f\[2\]\s*\+\s*a_f\[3\];\s*for\s+i\s+in\s+1\.\.3\s+loop\s+share_f\[i\]\s*:=\s*case\s+when\s+atk\s*>\s*0\s+then\s+a_f\[i\]\s*/\s*atk\s+else\s+0\s+end;', 'g'));
  if n <> 1 then
    raise exception '036 anchor combate share_f: % ocorrências — nada aplicado', n;
  end if;
  def := regexp_replace(def,
    'atk\s*:=\s*a_f\[1\]\s*\+\s*a_f\[2\]\s*\+\s*a_f\[3\];\s*for\s+i\s+in\s+1\.\.3\s+loop\s+share_f\[i\]\s*:=\s*case\s+when\s+atk\s*>\s*0\s+then\s+a_f\[i\]\s*/\s*atk\s+else\s+0\s+end;',
    '      sup_atk := private.support_active_for(''march'', null, m.id, null);
      sup_def := private.support_active_for(''village'', tv.id, null, null);
      sup_note := '''';
      if sup_atk.id is not null then
        if sup_atk.specialty = ''taijutsu'' then a_f[1] := a_f[1] * (1 + sup_atk.power);
        elsif sup_atk.specialty = ''ninjutsu'' then a_f[2] := a_f[2] * (1 + sup_atk.power);
        elsif sup_atk.specialty = ''genjutsu'' then
          a_f[3] := a_f[3] * (1 + sup_atk.power);
          morale_f := least(1, morale_f * (1 + sup_atk.power));
        else for i in 1..3 loop a_f[i] := a_f[i] * (1 + sup_atk.power * 0.7); end loop;
        end if;
        sup_note := sup_note || '' Domo do Hokage atacante ('' || sup_atk.specialty || '' +'' || round(sup_atk.power*100,1) || ''%).'';
      end if;
      if sup_def.id is not null then
        if sup_def.specialty = ''taijutsu'' then d_raw[1] := d_raw[1] * (1 + sup_def.power);
        elsif sup_def.specialty = ''ninjutsu'' then d_raw[2] := d_raw[2] * (1 + sup_def.power);
        elsif sup_def.specialty = ''genjutsu'' then
          d_raw[3] := d_raw[3] * (1 + sup_def.power);
          luck_f := 1 + (luck_f - 1) * (1 - least(0.8, sup_def.power * 4));
        else for i in 1..3 loop d_raw[i] := d_raw[i] * (1 + sup_def.power * case when sup_def.specialty = ''barreira'' then 1 else 0.7 end); end loop;
        end if;
        sup_note := sup_note || '' Domo do Hokage defensor ('' || sup_def.specialty || '' +'' || round(sup_def.power*100,1) || ''%).'';
      end if;
      atk := a_f[1] + a_f[2] + a_f[3];
      for i in 1..3 loop
        share_f[i] := case when atk > 0 then a_f[i] / atk else 0 end;');
  if position('support_active_for' in def) = 0 then
    raise exception '036 anchor combate — nada aplicado'; end if;
  -- ataque na origem quebra o círculo: ninjas voltam a defender a casa
  def := replace(def,
    '    else
      stationed := coalesce(tv.data->''stationed_support'',''[]''::jsonb);',
    '    else
      for sup_def in select * from private.hokage_supports
                      where origin_v = tv.id and status = ''active''
                        and owner is distinct from m.owner loop
        for k in select jsonb_object_keys(sup_def.circle) loop
          tv.data := jsonb_set(tv.data, array[''troops'', k],
            to_jsonb(coalesce((tv.data->''troops''->>k)::int,0)
                     + coalesce((sup_def.circle->>k)::int,0)));
        end loop;
        update private.hokage_supports set status = ''broken'',
          cooldown_until = private.now_ms() + 2 * 3600 * 1000
         where id = sup_def.id;
        perform private.notify(sup_def.owner, ''leader'',
          ''🌀 Círculo de Chakra quebrado'',
          ''Sua aldeia foi atacada e o círculo se desfez para defender a casa.'');
      end loop;
      stationed := coalesce(tv.data->''stationed_support'',''[]''::jsonb);');
  -- battle json ganha o domo (animação de batalha)
  def := replace(def, '''luck'', round(luck_f, 3),',
    '''support'', jsonb_build_object(''attacker'', case when sup_atk.id is null then null else private.support_json(sup_atk) end, ''defender'', case when sup_def.id is null then null else private.support_json(sup_def) end), ''luck'', round(luck_f, 3),');
  execute def;
end $$;
