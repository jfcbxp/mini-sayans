-- Império Shinobi — migração 029: item 8 da auditoria TW
-- 2026-12-27b (níveis/prestígio/habilidades de clã).
-- Aplicar DEPOIS da 028. NÃO aplicar sem backup + README-028-029.
--
-- PRESTÍGIO: nasce das ações coletivas do clã, sem ledger p/
-- farmar: prestígio calculado = OD total dos membros/25 +
-- pontos totais das aldeias/25 + 20 por aldeia + 15 por membro
-- (piso). O valor guardado (clans.prestige) só SOBE
-- (greatest guardado × calculado): membro saindo não derruba o
-- nível; recrutar veterano soma o histórico dele ao clã.
-- Atualiza no process_due_events (clan_prestige_tick), ao abrir
-- a tela do clã (get_clan) e ao usar o bônus. Subir de nível
-- notifica todos os membros.
-- NÍVEIS (prestígio p/ alcançar): 1:0 2:100 3:250 4:500 5:900
--   6:1500 7:2400 8:3600 9:5200 10:7500.
-- HABILIDADE: a partir do nível 2, líder/conselheiro escolhe UMA
--   habilidade ativa do clã (public.clan_choose_skill):
--     construcao  tempo de construção −1% por nível acima de 1
--     treino      tempo de treino/promoção −1% idem
--     marcha      tempo de marcha (ataque/apoio) −1% idem
--     defesa      poder de defesa da aldeia +1% idem
--   Bônus = min(nível−1, 5)% — teto 5%, modesto de propósito
--   (não quebra o balanceamento; Hokage/noite/muralha seguem
--   mandando). Trocar de habilidade: espera
--   game_config.clan_skill_cooldown_days (padrão 7) da última
--   troca; primeira escolha é livre. Vale p/ todos os membros,
--   aplicado no servidor (build/train/promote/march/
--   march_from_stationed/process defesa) — cliente só exibe.
-- Exposto: get_clan.prestige + clan.prestige/skill (to_jsonb),
--   get_state.clan_prestige, get_rankings.clans[].prestige/
--   prestige_level/clan_skill, RPC clan_prestige().
-- Patches guardados/idempotentes; âncora que não casa => EXCEÇÃO
-- nomeando a âncora (falha fechado, adaptar lendo o corpo vivo).

alter table private.game_config
  add column if not exists clan_skill_cooldown_days int not null default 7;
alter table private.clans
  add column if not exists prestige bigint not null default 0,
  add column if not exists skill text
    check (skill is null or skill in
      ('construcao','treino','marcha','defesa')),
  add column if not exists skill_changed_ms bigint;

create or replace function private.clan_level(p_prestige bigint)
returns int language sql immutable as $$
  select case
    when coalesce(p_prestige,0) >= 7500 then 10
    when coalesce(p_prestige,0) >= 5200 then 9
    when coalesce(p_prestige,0) >= 3600 then 8
    when coalesce(p_prestige,0) >= 2400 then 7
    when coalesce(p_prestige,0) >= 1500 then 6
    when coalesce(p_prestige,0) >= 900 then 5
    when coalesce(p_prestige,0) >= 500 then 4
    when coalesce(p_prestige,0) >= 250 then 3
    when coalesce(p_prestige,0) >= 100 then 2
    else 1 end $$;
create or replace function private.clan_level_at(p_level int)
returns bigint language sql immutable as $$
  select (array[0,100,250,500,900,1500,2400,3600,5200,7500])
         [least(10,greatest(1,coalesce(p_level,1)))]::bigint $$;

-- prestígio calculado das ações coletivas atuais
create or replace function private.clan_prestige_calc(p_cid bigint)
returns bigint language sql stable security definer
set search_path = private, public as $$
  select floor(
    coalesce((select sum(p.od_atk + p.od_def) from private.players p
               join private.clan_members m on m.user_id = p.user_id
              where m.clan_id = p_cid),0) / 25.0
    + coalesce((select sum(private.village_points(v.data))
                  from private.villages v
                  join private.clan_members m on m.user_id = v.owner
                 where m.clan_id = p_cid),0) / 25.0
    + 20 * (select count(*) from private.villages v
             join private.clan_members m on m.user_id = v.owner
            where m.clan_id = p_cid)
    + 15 * (select count(*) from private.clan_members
             where clan_id = p_cid))::bigint $$;

-- atualiza o guardado (só sobe) e devolve o bloco completo
create or replace function private.clan_prestige_info(p_cid bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare c record; calc bigint; old_level int; lvl int; cfg record;
begin
  if p_cid is null then return null; end if;
  select * into c from private.clans where id = p_cid for update;
  if not found then return null; end if;
  calc := private.clan_prestige_calc(p_cid);
  old_level := private.clan_level(c.prestige);
  if calc > c.prestige then
    update private.clans set prestige = calc where id = p_cid;
    c.prestige := calc;
  end if;
  lvl := private.clan_level(c.prestige);
  if lvl > old_level then
    perform private.notify(m.user_id, 'clan_join',
      '🏯 Clã subiu para o nível ' || lvl,
      'O clã ' || c.name || ' [' || c.tag || '] alcançou o nível '
      || lvl || ' de prestígio (' || c.prestige || ').'
      || case when c.skill is null and lvl >= 2
           then ' Líder/conselheiro já pode escolher a habilidade '
                || 'do clã na tela Clã.'
           else '' end)
      from private.clan_members m where m.clan_id = p_cid;
  end if;
  select * into cfg from private.game_config where id = 1;
  return jsonb_build_object(
    'prestige', c.prestige,
    'level', lvl,
    'level_at', private.clan_level_at(lvl),
    'next_level_at', case when lvl >= 10 then null
                       else private.clan_level_at(lvl + 1) end,
    'skill', c.skill,
    'skill_bonus_pct', case when c.skill is null or lvl < 2 then 0
                         else least(lvl - 1, 5) end,
    'skill_changed_ms', c.skill_changed_ms,
    'skill_cooldown_days', cfg.clan_skill_cooldown_days,
    'skill_available_ms', case
      when c.skill_changed_ms is null
           or cfg.clan_skill_cooldown_days <= 0 then null
      else c.skill_changed_ms
           + cfg.clan_skill_cooldown_days::bigint * 86400000 end,
    'members', (select count(*) from private.clan_members
                 where clan_id = p_cid),
    'villages', (select count(*) from private.villages v
                  join private.clan_members m on m.user_id = v.owner
                 where m.clan_id = p_cid),
    'points', coalesce((select sum(private.village_points(v.data))
                          from private.villages v
                          join private.clan_members m
                            on m.user_id = v.owner
                         where m.clan_id = p_cid),0),
    'od_total', coalesce((select sum(p.od_atk + p.od_def)
                            from private.players p
                            join private.clan_members m
                              on m.user_id = p.user_id
                           where m.clan_id = p_cid),0));
end $$;

create or replace function private.clan_prestige_tick()
returns int language plpgsql security definer
set search_path = private, public as $$
declare r record; n int := 0;
begin
  for r in select id from private.clans loop
    perform private.clan_prestige_info(r.id);
    n := n + 1;
  end loop;
  return n;
end $$;

-- fatores de bônus (1 = sem bônus)
create or replace function private.clan_skill_pct(
  p_uid uuid, p_skill text)
returns numeric language plpgsql security definer
set search_path = private, public as $$
declare cid bigint; info jsonb;
begin
  if p_uid is null then return 0; end if;
  cid := private.my_clan(p_uid);
  if cid is null then return 0; end if;
  if not exists (select 1 from private.clans
                  where id = cid and skill = p_skill) then
    return 0;
  end if;
  info := private.clan_prestige_info(cid);
  return coalesce((info->>'skill_bonus_pct')::numeric,0);
end $$;
create or replace function private.clan_bonus_factor(
  p_uid uuid, p_skill text)
returns numeric language sql security definer
set search_path = private, public as $$
  select 1 + private.clan_skill_pct(p_uid, p_skill) / 100.0 $$;
create or replace function private.clan_time_factor(
  p_uid uuid, p_skill text)
returns numeric language sql security definer
set search_path = private, public as $$
  select 1 - private.clan_skill_pct(p_uid, p_skill) / 100.0 $$;
revoke all on function private.clan_level(bigint),
  private.clan_level_at(int), private.clan_prestige_calc(bigint),
  private.clan_prestige_info(bigint), private.clan_prestige_tick(),
  private.clan_skill_pct(uuid,text),
  private.clan_bonus_factor(uuid,text),
  private.clan_time_factor(uuid,text)
  from public, anon, authenticated;

-- ===== RPCs públicas =====
create or replace function public.clan_prestige()
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  cid := private.my_clan(uid);
  return jsonb_build_object('ok', true, 'clan_id', cid,
    'prestige', private.clan_prestige_info(cid));
end $$;

create or replace function public.clan_choose_skill(p_skill text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; c record; info jsonb;
  cfg record; skill_label text;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  if not private.clan_can(uid,'edit') then
    raise exception 'só líder ou conselheiro escolhe a habilidade do clã';
  end if;
  if coalesce(p_skill,'') not in
       ('construcao','treino','marcha','defesa') then
    raise exception 'habilidade inválida: construcao, treino, marcha ou defesa';
  end if;
  info := private.clan_prestige_info(cid);
  if coalesce((info->>'level')::int,1) < 2 then
    raise exception 'habilidade do clã desbloqueia no nível 2 de prestígio (100) — o clã está no nível % com % de prestígio',
      info->>'level', info->>'prestige';
  end if;
  select * into c from private.clans where id = cid for update;
  if c.skill = p_skill then
    return jsonb_build_object('ok', true, 'skill', p_skill,
      'prestige', info);
  end if;
  select * into cfg from private.game_config where id = 1;
  if c.skill is not null and c.skill_changed_ms is not null
     and cfg.clan_skill_cooldown_days > 0
     and c.skill_changed_ms
         + cfg.clan_skill_cooldown_days::bigint * 86400000
         > private.now_ms() then
    raise exception 'troca de habilidade em espera: próxima troca só em % (intervalo de % dias)',
      to_char(to_timestamp((c.skill_changed_ms
        + cfg.clan_skill_cooldown_days::bigint * 86400000)/1000.0)
        at time zone 'America/Belem','DD/MM/YYYY'),
      cfg.clan_skill_cooldown_days;
  end if;
  update private.clans
     set skill = p_skill, skill_changed_ms = private.now_ms()
   where id = cid;
  skill_label := case p_skill
    when 'construcao' then '🏗️ Construção mais rápida'
    when 'treino' then '🥋 Treino mais rápido'
    when 'marcha' then '🐎 Marcha mais rápida'
    else '🛡️ Defesa mais forte' end;
  perform private.notify(m.user_id, 'clan_join',
    '🏯 Habilidade do clã: ' || skill_label,
    'O clã ' || c.name || ' [' || c.tag || '] escolheu '
    || skill_label || ' (bônus de '
    || (private.clan_prestige_info(cid)->>'skill_bonus_pct')
    || '% no nível atual, teto 5%). Vale p/ todos os membros.')
    from private.clan_members m where m.clan_id = cid;
  return jsonb_build_object('ok', true, 'skill', p_skill,
    'prestige', private.clan_prestige_info(cid));
end $$;
revoke all on function public.clan_prestige(),
  public.clan_choose_skill(text) from public, anon;
grant execute on function public.clan_prestige(),
  public.clan_choose_skill(text) to authenticated;

-- ===== patches: process / get_clan / get_state / rankings /
--       build / train / promote / march / stationed / defesa =====
do $$
declare def text; a text; done boolean;
begin
  -- process atualiza prestígio (depois da inatividade da 028)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then
    raise exception '029 anchor process: private.process_due_events não existe';
  end if;
  if position('clan_prestige_tick' in def) = 0 then
    a := 'perform private.process_inactivity(); -- 028 inatividade';
    if position(a in def) = 0 then
      a := 'perform private.market_tick();';
    end if;
    if position(a in def) = 0 then
      raise exception '029 anchor process-tick: process_inactivity/market_tick';
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10) || '  perform private.clan_prestige_tick(); -- 029 prestígio'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '029: process chama clan_prestige_tick';
  else raise notice '029: process já chama clan_prestige_tick'; end if;

  -- defesa do clã no process (d_raw ganha o fator do dono alvo)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if position('clan_bonus_factor(tv.owner' in def) = 0 then
    done := false;
    foreach a in array array[
      '* live_def_mult * case when night then 2 else 1 end;',
      '* live_def_mult*case when night then 2 else 1 end;',
      'live_def_mult * case when night then 2 else 1 end']
    loop
      if position(a in def) > 0 then
        def := replace(def, a,
          case when a like '*%' then '* ' else '' end
          || 'live_def_mult * private.clan_bonus_factor(tv.owner,''defesa'')'
          || ' * case when night then 2 else 1 end'
          || case when a like '%;' then ';' else '' end
          || ' -- 029 habilidade defesa');
        done := true;
        exit;
      end if;
    end loop;
    if not done then
      raise exception '029 anchor process-defesa: live_def_mult * case when night';
    end if;
    execute def;
    raise notice '029: defesa do clã no process';
  else raise notice '029: process já tem defesa do clã'; end if;

  -- get_clan expõe prestige
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_clan';
  if def is null then raise exception '029 anchor get_clan: não existe'; end if;
  if position('clan_prestige_info' in def) = 0 then
    a := '''my_role'', private.my_role(uid),';
    if position(a in def) = 0 then
      raise exception '029 anchor get_clan-my_role: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || '''prestige'', private.clan_prestige_info(cid), '
      || substring(def from position(a in def));
    execute def;
    raise notice '029: get_clan expõe prestige';
  else raise notice '029: get_clan já expõe prestige'; end if;

  -- get_state expõe clan_prestige
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '029 anchor get_state: não existe'; end if;
  if position('clan_prestige_info' in def) = 0 then
    a := '''account'', private.account_touch(uid),';
    if position(a in def) = 0 then
      a := '''population'',' ;
    end if;
    if position(a in def) = 0 then
      raise exception '029 anchor get_state-account/population';
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || '''clan_prestige'', '
      || 'private.clan_prestige_info(private.my_clan(uid)), '
      || substring(def from position(a in def));
    execute def;
    raise notice '029: get_state expõe clan_prestige';
  else raise notice '029: get_state já expõe clan_prestige'; end if;

  -- rankings: prestígio/nível/habilidade por clã
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_rankings';
  if def is not null and position('prestige_level' in def) = 0 then
    a := 'c.id = private.my_clan(uid) as mine';
    if position(a in def) = 0 then
      raise exception '029 anchor rankings-mine: %', a;
    end if;
    def := replace(def, a,
      'c.prestige, private.clan_level(c.prestige) as prestige_level, '
      || 'c.skill as clan_skill, ' || a);
    execute def;
    raise notice '029: rankings com prestígio';
  end if;

  -- build: tempo de construção
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'build';
  if def is null then raise exception '029 anchor build: não existe'; end if;
  if position('clan_time_factor' in def) = 0 then
    done := false;
    foreach a in array array[
      'power(1.05, -coalesce((v.data->''b''->>''main'')::int,1)) / speed;',
      'power(1.05,-coalesce((v.data->''b''->>''main'')::int,1))/speed;']
    loop
      if position(a in def) > 0 then
        def := replace(def, a,
          substr(a, 1, length(a) - 1)
          || ' * private.clan_time_factor(uid,''construcao''); -- 029');
        done := true;
        exit;
      end if;
    end loop;
    if not done then
      raise exception '029 anchor build-dur: power(1.05,...main...) / speed;';
    end if;
    execute def;
    raise notice '029: build com habilidade construção';
  else raise notice '029: build já tem habilidade'; end if;

  -- train: tempo por unidade
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'train';
  if def is null then raise exception '029 anchor train: não existe'; end if;
  if position('clan_time_factor' in def) = 0 then
    done := false;
    foreach a in array array[
      '/ speed;' || chr(10) || '  v.data := jsonb_set(v.data, ''{trainQ}''',
      '/ speed; v.data := jsonb_set(v.data, ''{trainQ}''',
      '/speed;' || chr(10) || '  v.data := jsonb_set(v.data, ''{trainQ}''']
    loop
      if position(a in def) > 0 then
        def := replace(def, a,
          ' / speed * private.clan_time_factor(uid,''treino''); -- 029'
          || chr(10) || '  v.data := jsonb_set(v.data, ''{trainQ}''');
        done := true;
        exit;
      end if;
    end loop;
    if not done then
      raise exception '029 anchor train-per: / speed; + trainQ';
    end if;
    execute def;
    raise notice '029: train com habilidade treino';
  else raise notice '029: train já tem habilidade'; end if;

  -- promote: per + next de todas as entradas da fila
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'promote';
  if def is null then raise exception '029 anchor promote: não existe'; end if;
  if position('clan_time_factor' in def) = 0 then
    a := '''per'',(cfg->>''t'')::numeric*60/speed,';
    if position(a in def) = 0 then
      raise exception '029 anchor promote-per: %', a;
    end if;
    def := replace(def, a,
      '''per'',(cfg->>''t'')::numeric*60/speed'
      || '*private.clan_time_factor(uid,''treino''),');
    a := '''next'', private.now_ms() + ((cfg->>''t'')::numeric*60000/speed)::bigint';
    if position(a in def) > 0 then
      def := replace(def, a,
        '''next'', private.now_ms() + ((cfg->>''t'')::numeric*60000/speed'
        || '*private.clan_time_factor(uid,''treino''))::bigint');
    end if;
    execute def;
    raise notice '029: promote com habilidade treino';
  else raise notice '029: promote já tem habilidade'; end if;

  -- march: tempo de marcha
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'march';
  if def is null then raise exception '029 anchor march: não existe'; end if;
  if position('clan_time_factor' in def) = 0 then
    a := 'arrive := private.now_ms() + (dist * spd * 60000 / speed)::bigint;';
    if position(a in def) = 0 then
      raise exception '029 anchor march-arrive: %', a;
    end if;
    def := replace(def, a,
      'arrive := private.now_ms() + (dist * spd * 60000 / speed'
      || ' * private.clan_time_factor(uid,''marcha''))::bigint; -- 029');
    execute def;
    raise notice '029: march com habilidade marcha';
  else raise notice '029: march já tem habilidade'; end if;

  -- march_from_stationed: idem
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'march_from_stationed';
  if def is not null and position('clan_time_factor' in def) = 0 then
    a := '+ (dist * coalesce(spd,10) * 60000 / speed)::bigint;';
    if position(a in def) = 0 then
      raise exception '029 anchor stationed-arrive: %', a;
    end if;
    def := replace(def, a,
      '+ (dist * coalesce(spd,10) * 60000 / speed'
      || ' * private.clan_time_factor(uid,''marcha''))::bigint; -- 029');
    execute def;
    raise notice '029: march_from_stationed com habilidade marcha';
  end if;
end $$;
