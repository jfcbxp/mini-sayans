-- Império Shinobi — migração 028: itens 10 e 9 da auditoria TW
-- 2026-12-27b (razão máxima de ataque + inatividade/restart).
-- NÃO aplicar sem backup + README-028-029 (ordem exata).
--
-- ITEM 10 — RAZÃO MÁXIMA DE ATAQUE (anti-esmagamento):
--   game_config.attack_ratio_max (padrão 20) e attack_ratio_days
--   (padrão 30). Regra clara: enquanto o mundo OU a conta do
--   DEFENSOR tiver menos de attack_ratio_days, um jogador não pode
--   ATACAR outro jogador se (pontos totais do atacante) >
--   attack_ratio_max × (pontos totais do defensor). Pontos = soma
--   de village_points de TODAS as aldeias do jogador. Vale p/
--   march e march_from_stationed (inclui Emissário/conquista);
--   NÃO vale contra abandonada, apoio, espionagem nem si mesmo.
--   Sem isenção de clã/aliado (conquista combinada espera o menor
--   crescer ou a janela acabar — decisão documentada). A checagem
--   é no ENVIO da marcha (como no TW); marcha já a caminho não é
--   cancelada se os pontos mudarem. world_started_ms nasce do
--   cadastro mais antigo (ou agora, se mundo vazio). Desligar:
--   update game_config set attack_ratio_max = 0.
--   Erro nomeia os pontos dos dois, a razão e até quando vale.
--   Exposto: get_state.account.attack_ratio (meus pontos, janela
--   como defensor) e map_around[].owner_points/attack_ratio/
--   ratio_blocked/ratio_until_ms (contra mim, agora).
--
-- ITEM 9 — INATIVIDADE → ABANDONADA + RESTART:
--   players.last_seen_ms é tocado por get_state (account_touch,
--   no máximo 1 escrita a cada 5 min). Quem ficar
--   game_config.inactivity_days (padrão 14) sem entrar tem as
--   aldeias convertidas em ABANDONADAS no process_due_events
--   (private.process_inactivity, chamado no início do process):
--   prédios/tropas/recursos FICAM como estão (filas de obra/
--   treino/feridos são limpas, lealdade volta a 100, nome fica);
--   marchas próprias em voo voltam p/ a aldeia de origem (tropas
--   e saque entram nela); ofertas abertas do mercado são
--   canceladas com custódia devolvida; apoio estacionado próprio
--   e ANBU posicionado voltam p/ a aldeia de origem; Hokage vivo
--   se aposenta/morre p/ a linhagem (próximo nasce nível 1);
--   moedas de conquista zeram; OD e nome ficam. Clã: sai do clã;
--   se era líder, a liderança passa p/ o membro mais antigo
--   (conselheiro > diplomata > recrutador > membro); clã de 1
--   membro é dissolvido. Todos são notificados. Ao voltar, a
--   conta refunda sem convite (refound_village, já existente) e
--   ganha proteção de iniciante de novo. Jogadores existentes
--   ganham last_seen = agora na migração (ninguém é punido por
--   um relógio que não existia). Desligar: inactivity_days = 0.
--   RESTART voluntário: public.restart_account(p_confirm) exige
--   p_confirm = 'REINICIAR'; converte as aldeias como acima e
--   funda spawn novo perto do centro (refound), com proteção de
--   iniciante. Trava anti-abuso: game_config.restart_cooldown_days
--   (padrão 7) entre restarts e proibido com ataque inimigo a
--   caminho p/ as próprias aldeias (não foge de conquista).
--   public.account_status() devolve o mesmo bloco de
--   get_state.account sem precisar do estado inteiro.
-- Patches guardados/idempotentes; âncora que não casa => EXCEÇÃO
-- nomeando a âncora (falha fechado, adaptar lendo o corpo vivo).

-- ===== schema / config =====
alter table private.game_config
  add column if not exists attack_ratio_max numeric not null default 20,
  add column if not exists attack_ratio_days int not null default 30,
  add column if not exists world_started_ms bigint,
  add column if not exists inactivity_days int not null default 14,
  add column if not exists restart_cooldown_days int not null default 7;
alter table private.players
  add column if not exists last_seen_ms bigint,
  add column if not exists inactive_processed_ms bigint,
  add column if not exists abandoned_ms bigint,
  add column if not exists last_restart_ms bigint;

-- mundo começou no cadastro mais antigo; sem jogadores, agora
update private.game_config
   set world_started_ms = coalesce(
     (select (extract(epoch from min(created_at)) * 1000)::bigint
        from private.players),
     private.now_ms())
 where id = 1 and world_started_ms is null;
-- relógio de inatividade começa na migração p/ quem já joga
update private.players set last_seen_ms = private.now_ms()
 where last_seen_ms is null;

-- ===== helpers: pontos / razão / conta =====
create or replace function private.player_points(p_uid uuid)
returns int language sql stable security definer
set search_path = private, public as $$
  select coalesce((select sum(private.village_points(v.data))
                     from private.villages v where v.owner = p_uid),0)::int $$;

create or replace function private.ratio_until_ms(p_defender uuid)
returns bigint language sql stable security definer
set search_path = private, public as $$
  select case
    when p_defender is null
      or coalesce((select attack_ratio_max from private.game_config
                    where id = 1),0) <= 0
      or coalesce((select attack_ratio_days from private.game_config
                    where id = 1),0) <= 0
      or not exists (select 1 from private.players
                      where user_id = p_defender)
    then null
    else greatest(
           coalesce((select world_started_ms from private.game_config
                      where id = 1), private.now_ms()),
           (select (extract(epoch from created_at) * 1000)::bigint
              from private.players where user_id = p_defender))
         + (select attack_ratio_days from private.game_config where id = 1)
           ::bigint * 86400000
    end $$;

create or replace function private.attack_ratio_info(
  p_attacker uuid, p_defender uuid)
returns jsonb language plpgsql stable security definer
set search_path = private, public as $$
declare cfg record; until_ms bigint; atk_pts int; def_pts int;
begin
  select * into cfg from private.game_config where id = 1;
  until_ms := private.ratio_until_ms(p_defender);
  atk_pts := private.player_points(p_attacker);
  def_pts := private.player_points(p_defender);
  return jsonb_build_object(
    'max_ratio', cfg.attack_ratio_max,
    'days', cfg.attack_ratio_days,
    'world_started_ms', cfg.world_started_ms,
    'until_ms', until_ms,
    'active', until_ms is not null and until_ms > private.now_ms(),
    'attacker_points', atk_pts,
    'defender_points', def_pts,
    'ratio', case when def_pts > 0
               then round(atk_pts::numeric / def_pts, 2) else null end,
    'blocked', until_ms is not null and until_ms > private.now_ms()
               and p_attacker is not null and p_defender is not null
               and p_attacker <> p_defender
               and atk_pts > cfg.attack_ratio_max * greatest(1, def_pts));
end $$;

-- bloco de conta exposto ao cliente; toca last_seen (throttle 5 min)
create or replace function private.account_touch(p_uid uuid)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare cfg record; pl record; nowm bigint := private.now_ms();
begin
  if p_uid is null then return null; end if;
  select * into pl from private.players where user_id = p_uid for update;
  if not found then return null; end if;
  if pl.last_seen_ms is null or pl.last_seen_ms < nowm - 300000 then
    update private.players set last_seen_ms = nowm where user_id = p_uid;
    pl.last_seen_ms := nowm;
  end if;
  select * into cfg from private.game_config where id = 1;
  return jsonb_build_object(
    'last_seen_ms', pl.last_seen_ms,
    'inactivity_days', cfg.inactivity_days,
    'inactive_deadline_ms', case when cfg.inactivity_days > 0
      then pl.last_seen_ms + cfg.inactivity_days::bigint * 86400000
      else null end,
    'abandoned_ms', pl.abandoned_ms,
    'last_restart_ms', pl.last_restart_ms,
    'restart_cooldown_days', cfg.restart_cooldown_days,
    'restart_available_ms', case
      when pl.last_restart_ms is null or cfg.restart_cooldown_days <= 0
      then null
      else pl.last_restart_ms
           + cfg.restart_cooldown_days::bigint * 86400000 end,
    'villages', (select count(*) from private.villages where owner = p_uid),
    'attack_ratio', private.attack_ratio_info(p_uid, p_uid)
      || jsonb_build_object('my_points', private.player_points(p_uid)));
end $$;
revoke all on function private.player_points(uuid),
  private.ratio_until_ms(uuid),
  private.attack_ratio_info(uuid,uuid),
  private.account_touch(uuid)
  from public, anon, authenticated;

-- ===== attack_guard com razão máxima (base 027 + item 10) =====
create or replace function private.attack_guard(
  p_uid uuid, p_pop_village bigint, p_target_owner uuid,
  p_kind text, p_troops jsonb)
returns void language plpgsql security definer
set search_path = private, public as $$
declare troop_pop int; need int; vdata jsonb; ri jsonb;
begin
  if p_kind <> 'attack' then return; end if;
  if coalesce((p_troops->>'anbu')::int,0) > 0 then
    raise exception 'ANBU não luta em ataque — ANBU é só espião (espione ou posicione no mapa)';
  end if;
  if p_target_owner is null or p_target_owner = p_uid then return; end if;
  if exists (select 1 from private.game_config
              where id = 1 and domination_freeze
                and finished_ms is not null) then
    raise exception 'mundo encerrado por dominação — ataques a jogador estão congelados';
  end if;
  if private.is_protected(p_uid) then
    raise exception 'proteção de iniciante: você não ataca jogador até % (abandonada pode)',
      to_char(to_timestamp(private.protected_until_ms(p_uid)/1000.0)
              at time zone 'America/Belem','DD/MM HH24:MI');
  end if;
  if private.is_protected(p_target_owner) then
    raise exception 'jogador em proteção de iniciante até % — não pode ser atacado',
      to_char(to_timestamp(private.protected_until_ms(p_target_owner)/1000.0)
              at time zone 'America/Belem','DD/MM HH24:MI');
  end if;
  -- 028 item 10: razão máxima de pontos no início do mundo/conta
  ri := private.attack_ratio_info(p_uid, p_target_owner);
  if coalesce((ri->>'blocked')::boolean,false) then
    raise exception 'razão máxima de ataque: você tem % pontos e o defensor % (%:1, limite %:1 nos primeiros % dias do mundo/conta, até %) — ataque alguém do seu tamanho ou uma aldeia abandonada',
      ri->>'attacker_points', ri->>'defender_points', ri->>'ratio',
      ri->>'max_ratio', ri->>'days',
      to_char(to_timestamp((ri->>'until_ms')::bigint/1000.0)
              at time zone 'America/Belem','DD/MM/YYYY');
  end if;
  select coalesce(sum(coalesce((private.units()->e.key->>'pop')::int,1)
                      * greatest(0, e.value::int)),0)::int
    into troop_pop
    from jsonb_each_text(coalesce(p_troops,'{}'::jsonb)) e
   where e.value ~ '^-?[0-9]+$';
  select data into vdata from private.villages where id = p_pop_village;
  need := greatest(1, ceil(0.01 * private.pop_used(p_pop_village, vdata))::int);
  if troop_pop < need then
    raise exception 'fake limit: ataque a jogador exige pelo menos % de população em tropas (1%% da aldeia); você mandou %',
      need, troop_pop;
  end if;
end $$;
revoke all on function private.attack_guard(uuid,bigint,uuid,text,jsonb)
  from public, anon, authenticated;

-- ===== conversão p/ abandonada (inatividade e restart) =====
-- NÃO chama process_due_events (é chamada de dentro dele).
create or replace function private.abandon_player(
  p_uid uuid, p_reason text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare pl record; v record; m record; o record; st record; ap record;
  cid bigint; cname text; my_role text; n_members int;
  new_leader uuid; new_leader_name text; dissolved boolean := false;
  vlist jsonb := '[]'::jsonb; k text; home_id bigint; d jsonb;
  reason_txt text := case p_reason when 'restart'
    then 'reiniciou a conta' else 'ficou inativo' end;
begin
  select * into pl from private.players where user_id = p_uid for update;
  if not found then return jsonb_build_object('ok', false); end if;

  -- ofertas abertas: cancela e devolve a custódia (teto do armazém)
  for o in select * from private.market_offers
            where owner = p_uid and status = 'open' for update loop
    update private.market_offers set status = 'cancelled' where id = o.id;
    select * into v from private.villages where id = o.village_id for update;
    if found and v.owner = p_uid then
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
  end loop;

  -- marchas próprias em voo: tropas/saque voltam p/ a origem
  -- (return/wounded voltam p/ o destino, se ainda for dele)
  for m in select * from private.marches
            where owner = p_uid and not done for update loop
    home_id := case
      when m.kind in ('return','wounded')
           and exists (select 1 from private.villages
                        where id = m.to_v and owner = p_uid)
      then m.to_v
      when (m.meta->>'home_v') ~ '^[0-9]+$'
           and exists (select 1 from private.villages
                        where id = (m.meta->>'home_v')::bigint
                          and owner = p_uid)
      then (m.meta->>'home_v')::bigint
      when exists (select 1 from private.villages
                    where id = m.from_v and owner = p_uid)
      then m.from_v else null end;
    if home_id is not null then
      select data into d from private.villages where id = home_id for update;
      d := private.tick_data(d);
      for k in select jsonb_object_keys(coalesce(m.troops,'{}'::jsonb)) loop
        if (m.troops->>k) ~ '^[0-9]+$' then
          d := jsonb_set(d, array['troops',k], to_jsonb(
            coalesce((d->'troops'->>k)::int,0) + (m.troops->>k)::int));
        end if;
      end loop;
      d := jsonb_set(d, '{res}', to_jsonb(array[
        least(private.cap((d->'b'->>'warehouse')::int),
          (d->'res'->>0)::numeric + coalesce((m.loot->>0)::numeric,0)),
        least(private.cap((d->'b'->>'warehouse')::int),
          (d->'res'->>1)::numeric + coalesce((m.loot->>1)::numeric,0)),
        least(private.cap((d->'b'->>'warehouse')::int),
          (d->'res'->>2)::numeric + coalesce((m.loot->>2)::numeric,0))]));
      update private.villages set data = d where id = home_id;
    end if;
    delete from private.marches where id = m.id;
  end loop;

  -- apoio estacionado próprio volta p/ a aldeia de origem
  for st in select * from private.stationed_troops
             where owner = p_uid for update loop
    if exists (select 1 from private.villages
                where id = st.from_v and owner = p_uid) then
      select data into d from private.villages
       where id = st.from_v for update;
      for k in select jsonb_object_keys(coalesce(st.troops,'{}'::jsonb)) loop
        if (st.troops->>k) ~ '^[0-9]+$' then
          d := jsonb_set(d, array['troops',k], to_jsonb(
            coalesce((d->'troops'->>k)::int,0) + (st.troops->>k)::int));
        end if;
      end loop;
      update private.villages set data = d where id = st.from_v;
    end if;
    delete from private.stationed_troops where id = st.id;
  end loop;

  -- ANBU posicionado volta p/ a origem
  for ap in select * from private.anbu_posts where owner = p_uid loop
    if exists (select 1 from private.villages
                where id = ap.from_v and owner = p_uid) then
      update private.villages
         set data = jsonb_set(data, '{troops,anbu}', to_jsonb(
               coalesce((data->'troops'->>'anbu')::int,0) + 1))
       where id = ap.from_v;
    end if;
  end loop;
  delete from private.anbu_posts where owner = p_uid;

  -- Hokage vivo entra p/ a linhagem (próximo nasce nível 1)
  update private.leaders
     set alive = false, status = 'dead', died_ms = private.now_ms(),
         cause = case p_reason when 'restart'
           then 'aposentou-se no restart da conta'
           else 'desapareceu com a inatividade do jogador' end
   where owner = p_uid and alive;

  -- aldeias viram abandonadas mantendo prédios/tropas/recursos
  for v in select * from private.villages
            where owner = p_uid order by id for update loop
    v.data := private.tick_data(v.data);
    v.data := jsonb_set(v.data, '{buildQ}', '[]'::jsonb);
    v.data := jsonb_set(v.data, '{trainQ}', '[]'::jsonb);
    v.data := jsonb_set(v.data, '{woundedQ}', '[]'::jsonb);
    v.data := jsonb_set(v.data, '{loyalty}', to_jsonb(100));
    update private.villages set owner = null, data = v.data where id = v.id;
    vlist := vlist || jsonb_build_array(jsonb_build_object(
      'id', v.id, 'name', v.name, 'x', v.x, 'y', v.y));
  end loop;

  -- clã: sai; liderança passa ao mais antigo; clã solo dissolve
  cid := private.my_clan(p_uid);
  if cid is not null then
    select name into cname from private.clans where id = cid;
    my_role := private.my_role(p_uid);
    select count(*) into n_members from private.clan_members
     where clan_id = cid;
    delete from private.clan_claims where claimed_by = p_uid;
    delete from private.clan_members where user_id = p_uid;
    delete from private.forum_reads where user_id = p_uid;
    if n_members <= 1 then
      delete from private.clans where id = cid;
      dissolved := true;
    else
      if my_role = 'leader' then
        select cm.user_id, p.name into new_leader, new_leader_name
          from private.clan_members cm
          join private.players p on p.user_id = cm.user_id
         where cm.clan_id = cid
         order by case cm.role when 'counselor' then 0
                               when 'diplomat' then 1
                               when 'recruiter' then 2 else 3 end,
                  cm.joined_ms, p.name
         limit 1;
        update private.clan_members set role = 'leader'
         where user_id = new_leader;
      end if;
      perform private.notify(cm.user_id, 'clan_join',
        '🏯 ' || pl.name || ' saiu do clã',
        pl.name || ' ' || reason_txt || ': as aldeias dele viraram '
        || 'abandonadas e ele saiu do clã ' || cname || '.'
        || case when new_leader_name is not null
             then ' Nova liderança: ' || new_leader_name || '.'
             else '' end)
        from private.clan_members cm where cm.clan_id = cid;
    end if;
  end if;

  delete from private.clan_invites where user_id = p_uid;
  delete from private.clan_applications where user_id = p_uid;
  delete from private.invites where from_user = p_uid and used_by is null;

  update private.players
     set coins = 0, abandoned_ms = private.now_ms(),
         inactive_processed_ms = private.now_ms()
   where user_id = p_uid;
  insert into private.audit_log(account, at_ms, action, detail)
  values (p_uid, private.now_ms(),
          case p_reason when 'restart' then 'restart_abandon'
                        else 'inactive_abandon' end,
          jsonb_build_object('villages', vlist, 'clan_id', cid,
                             'dissolved', dissolved,
                             'new_leader', new_leader_name));
  perform private.notify(p_uid, 'conquest',
    case p_reason when 'restart' then '🔄 Conta reiniciada'
                  else '🏯 Suas aldeias viraram abandonadas' end,
    case p_reason when 'restart'
      then 'Você reiniciou: suas aldeias antigas viraram abandonadas '
           || '(prédios e tropas ficaram nelas) e uma nova aldeia '
           || 'nasceu perto do centro, com proteção de iniciante.'
      else 'Você ficou ' ||
           (select inactivity_days from private.game_config where id = 1)
           || ' dias sem entrar: suas aldeias viraram abandonadas '
           || '(prédios e tropas ficaram nelas) e você saiu do clã. '
           || 'Pode fundar uma nova aldeia sem convite, com proteção '
           || 'de iniciante.' end);
  return jsonb_build_object('ok', true, 'villages', vlist,
    'clan_id', cid, 'clan_dissolved', dissolved,
    'new_leader', new_leader_name);
end $$;

create or replace function private.process_inactivity()
returns int language plpgsql security definer
set search_path = private, public as $$
declare cfg record; r record; n int := 0; deadline bigint;
begin
  select * into cfg from private.game_config where id = 1;
  if coalesce(cfg.inactivity_days,0) <= 0 then return 0; end if;
  deadline := private.now_ms()
    - cfg.inactivity_days::bigint * 86400000;
  for r in
    select p.user_id from private.players p
     where coalesce(p.last_seen_ms,
             (extract(epoch from p.created_at) * 1000)::bigint) < deadline
       and (p.inactive_processed_ms is null
            or p.inactive_processed_ms
               < coalesce(p.last_seen_ms,
                   (extract(epoch from p.created_at) * 1000)::bigint))
     order by p.last_seen_ms nulls first
     limit 20
  loop
    if exists (select 1 from private.villages where owner = r.user_id)
       or private.my_clan(r.user_id) is not null then
      perform private.abandon_player(r.user_id, 'inactivity');
      n := n + 1;
    else
      update private.players
         set inactive_processed_ms = private.now_ms()
       where user_id = r.user_id;
    end if;
  end loop;
  return n;
end $$;
revoke all on function private.abandon_player(uuid,text),
  private.process_inactivity()
  from public, anon, authenticated;

-- ===== RPCs públicas: account_status + restart_account =====
create or replace function public.account_status()
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  return jsonb_build_object('ok', true,
    'account', private.account_touch(uid));
end $$;

create or replace function public.restart_account(p_confirm text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); cfg record; pl record; r jsonb; ab jsonb;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if coalesce(p_confirm,'') <> 'REINICIAR' then
    raise exception 'confirmação inválida: digite REINICIAR para reiniciar a conta';
  end if;
  perform private.process_due_events();
  select * into pl from private.players where user_id = uid for update;
  if not found then raise exception 'entre no mundo primeiro'; end if;
  select * into cfg from private.game_config where id = 1;
  if pl.last_restart_ms is not null and cfg.restart_cooldown_days > 0
     and pl.last_restart_ms
         + cfg.restart_cooldown_days::bigint * 86400000
         > private.now_ms() then
    raise exception 'restart em espera: próximo restart só em % (intervalo de % dias)',
      to_char(to_timestamp((pl.last_restart_ms
        + cfg.restart_cooldown_days::bigint * 86400000)/1000.0)
        at time zone 'America/Belem','DD/MM/YYYY'),
      cfg.restart_cooldown_days;
  end if;
  if exists (select 1 from private.marches m
              join private.villages v on v.id = m.to_v
             where not m.done and m.kind = 'attack'
               and m.owner is not null and m.owner <> uid
               and v.owner = uid) then
    raise exception 'há ataque inimigo a caminho das suas aldeias — restart bloqueado até ele chegar (não foge de conquista)';
  end if;
  perform private.account_touch(uid);
  ab := private.abandon_player(uid, 'restart');
  update private.players set last_restart_ms = private.now_ms()
   where user_id = uid;
  r := public.refound_village();
  return jsonb_build_object('ok', true, 'abandoned', ab,
    'spawn', r->'spawn', 'village', r->'village',
    'account', private.account_touch(uid));
end $$;
revoke all on function public.account_status(),
  public.restart_account(text) from public, anon;
grant execute on function public.account_status(),
  public.restart_account(text) to authenticated;

-- ===== patches: process / get_state / map_around =====
do $$
declare def text; a text;
begin
  -- process chama a inatividade no início (antes das marchas)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then
    raise exception '028 anchor process: private.process_due_events não existe';
  end if;
  if position('process_inactivity' in def) = 0 then
    a := 'perform private.market_tick();';
    if position(a in def) = 0 then
      raise exception '028 anchor process-market_tick: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || 'perform private.process_inactivity(); -- 028 inatividade'
      || chr(10) || '  '
      || substring(def from position(a in def));
    execute def;
    raise notice '028: process chama process_inactivity';
  else raise notice '028: process já chama process_inactivity'; end if;

  -- get_state expõe account (e toca last_seen)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '028 anchor get_state: não existe'; end if;
  if position('account_touch' in def) = 0 then
    a := '''population'',' ;
    if position(a in def) = 0 then
      raise exception '028 anchor get_state-population: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || '''account'', private.account_touch(uid), '
      || substring(def from position(a in def));
    execute def;
    raise notice '028: get_state expõe account';
  else raise notice '028: get_state já expõe account'; end if;

  -- map_around expõe pontos do dono + razão contra mim
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'map_around';
  if def is null then raise exception '028 anchor map: não existe'; end if;
  if position('owner_points' in def) = 0 then
    a := 'private.is_protected(v.owner) as protected,';
    if position(a in def) = 0 then
      raise exception '028 anchor map-protected (024): %', a;
    end if;
    def := replace(def, a, a
      || ' private.player_points(v.owner) as owner_points,'
      || ' (private.attack_ratio_info(auth.uid(), v.owner)->>''ratio'')::numeric as attack_ratio,'
      || ' coalesce((private.attack_ratio_info(auth.uid(), v.owner)->>''blocked'')::boolean,false) as ratio_blocked,'
      || ' private.ratio_until_ms(v.owner) as ratio_until_ms,');
    a := '''protected'', false, ''protected_until_ms'', null, ';
    if position(a in def) > 0 then
      def := replace(def, a, a
        || '''owner_points'', null, ''attack_ratio'', null, '
        || '''ratio_blocked'', false, ''ratio_until_ms'', null, ');
    end if;
    execute def;
    raise notice '028: map_around expõe owner_points/razão';
  else raise notice '028: map_around já expõe owner_points'; end if;
end $$;
