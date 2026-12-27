-- Império Shinobi — migração 027: relatórios completos + clã
-- (claims/circular/candidatura) + fórum/mensagens + dominação/fim
-- de mundo + rankings/badges
-- Auditoria 2026-12-27: relatórios teto 30 sem apagar/compartilhar;
-- clã sem claims/circular/candidatura; fórum sem editar/apagar
-- tópico; mensagens sem apagar/bloquear; notificações/mensagens
-- teto 50 sem paginação; dominação só percentual, sem fim de mundo;
-- sem badge de convite de clã/fórum/mercado.
--
-- DOMINAÇÃO: game_config.domination_pct (padrão 80% das aldeias de
-- jogador) sustentado por domination_days (padrão 3) => vencedor
-- registrado (clã, ou jogador sem clã), todos notificados uma vez.
-- domination_freeze (padrão false): se true, ataque a jogador é
-- barrado depois do fim. Sem freeze o mundo continua (João decide
-- quando encerrar de verdade). Checagem em get_state/get_rankings.
-- Continente: mundo 450-549 é um continente só (K55); ranking por
-- continente não faz sentido aqui (documentado, não implementado).

-- ===== relatórios: paginar / apagar / compartilhar =====
create or replace function public.report_list(
  p_limit int default 30, p_offset int default 0)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  p_limit := least(100, greatest(1, coalesce(p_limit,30)));
  p_offset := greatest(0, coalesce(p_offset,0));
  return jsonb_build_object(
    'reports', coalesce((select jsonb_agg(to_jsonb(rr) order by rr.at_ms desc)
      from (select * from private.reports where account = uid
             order by at_ms desc limit p_limit offset p_offset) rr),
      '[]'::jsonb),
    'total', (select count(*) from private.reports where account = uid),
    'unread', (select count(*) from private.reports
                where account = uid and not read),
    'limit', p_limit, 'offset', p_offset);
end $$;
create or replace function public.report_delete(p_id bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  delete from private.reports where id = p_id and account = uid;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'relatório inválido'; end if;
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.report_share(
  p_id bigint, p_player text default null, p_clan boolean default false)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); r record; target uuid; sent int := 0;
  my_name text;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select * into r from private.reports where id = p_id and account = uid;
  if not found then raise exception 'relatório inválido'; end if;
  select name into my_name from private.players where user_id = uid;
  if coalesce(p_clan,false) then
    if private.my_clan(uid) is null then
      raise exception 'você não está num clã';
    end if;
    insert into private.reports(account, at_ms, title, body, battle)
    select cm.user_id, private.now_ms(),
           '📜 ' || r.title || ' (compartilhado por ' || my_name || ')',
           r.body, r.battle
      from private.clan_members cm
     where cm.clan_id = private.my_clan(uid) and cm.user_id <> uid;
    get diagnostics sent = row_count;
    perform private.notify(cm.user_id, 'report',
      'Relatório compartilhado no clã',
      my_name || ' compartilhou: ' || r.title)
      from private.clan_members cm
     where cm.clan_id = private.my_clan(uid) and cm.user_id <> uid;
  else
    select user_id into target from private.players
     where lower(name) = lower(btrim(coalesce(p_player,'')));
    if target is null then raise exception 'jogador não encontrado'; end if;
    if target = uid then raise exception 'você já tem esse relatório'; end if;
    insert into private.reports(account, at_ms, title, body, battle)
    values (target, private.now_ms(),
            '📜 ' || r.title || ' (compartilhado por ' || my_name || ')',
            r.body, r.battle);
    sent := 1;
    perform private.notify(target, 'report', 'Relatório compartilhado',
      my_name || ' compartilhou um relatório com você: ' || r.title);
  end if;
  return jsonb_build_object('ok', true, 'sent', sent);
end $$;
revoke all on function public.report_list(int,int),
  public.report_delete(bigint), public.report_share(bigint,text,boolean)
  from public, anon;
grant execute on function public.report_list(int,int),
  public.report_delete(bigint), public.report_share(bigint,text,boolean)
  to authenticated;

-- ===== clã: claims, circular, candidatura =====
create table if not exists private.clan_claims(
  id bigint generated always as identity primary key,
  clan_id bigint not null references private.clans(id) on delete cascade,
  village_id bigint not null references private.villages(id) on delete cascade,
  claimed_by uuid not null references private.players(user_id) on delete cascade,
  note text not null default '' check (char_length(note) <= 200),
  created_ms bigint not null default private.now_ms(),
  unique (clan_id, village_id));
create table if not exists private.clan_applications(
  id bigint generated always as identity primary key,
  clan_id bigint not null references private.clans(id) on delete cascade,
  user_id uuid not null references private.players(user_id) on delete cascade,
  message text not null default '' check (char_length(message) <= 500),
  status text not null default 'pending'
    check (status in ('pending','accepted','rejected')),
  created_ms bigint not null default private.now_ms(),
  unique (clan_id, user_id));
alter table private.clans
  add column if not exists open boolean not null default false;
alter table private.clan_claims enable row level security;
alter table private.clan_applications enable row level security;
revoke all on private.clan_claims, private.clan_applications
  from public, anon, authenticated;

create or replace function public.claim_create(
  p_x int, p_y int, p_note text default '')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; vid bigint; claim_id bigint;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  select id into vid from private.villages where x = p_x and y = p_y;
  if vid is null then vid := private.ensure_abandoned(p_x, p_y); end if;
  if vid is null then raise exception 'não há aldeia nesse campo'; end if;
  insert into private.clan_claims(clan_id, village_id, claimed_by, note)
  values (cid, vid, uid, left(coalesce(p_note,''),200))
  on conflict (clan_id, village_id) do update
    set claimed_by = excluded.claimed_by, note = excluded.note,
        created_ms = private.now_ms()
  returning id into claim_id;
  return jsonb_build_object('ok', true, 'claim', claim_id);
end $$;
create or replace function public.claim_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint := private.my_clan(auth.uid());
begin
  if cid is null then raise exception 'você não está num clã'; end if;
  return jsonb_build_object('claims', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'x', v.x, 'y', v.y, 'village', v.name,
      'owner_name', (select name from private.players
                      where user_id = v.owner),
      'claimed_by_name', (select name from private.players
                           where user_id = c.claimed_by),
      'mine', c.claimed_by = uid, 'note', c.note,
      'created_ms', c.created_ms) order by c.created_ms desc)
      from private.clan_claims c
      join private.villages v on v.id = c.village_id
     where c.clan_id = cid), '[]'::jsonb));
end $$;
create or replace function public.claim_delete(p_id bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  delete from private.clan_claims
   where id = p_id and clan_id = private.my_clan(uid)
     and (claimed_by = uid or private.clan_can(uid,'edit'));
  get diagnostics n = row_count;
  if n = 0 then raise exception 'claim inválido ou sem permissão'; end if;
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.clan_circular(
  p_subject text, p_body text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint := private.my_clan(auth.uid());
  sent int;
begin
  if cid is null then raise exception 'você não está num clã'; end if;
  if not (private.clan_can(uid,'edit') or private.clan_can(uid,'diplomacy')) then
    raise exception 'só líder/conselheiro/diplomata manda circular';
  end if;
  if char_length(btrim(coalesce(p_body,''))) not between 1 and 2000 then
    raise exception 'mensagem deve ter 1 a 2000 caracteres';
  end if;
  insert into private.messages(from_user, to_user, subject, body)
  select uid, cm.user_id,
         left('📣 ' || coalesce(nullif(btrim(p_subject),''),'Circular do clã'),80),
         btrim(p_body)
    from private.clan_members cm
   where cm.clan_id = cid and cm.user_id <> uid;
  get diagnostics sent = row_count;
  perform private.notify(cm.user_id, 'message', 'Circular do clã',
    (select name from private.players where user_id = uid)
    || ' mandou uma circular do clã.')
    from private.clan_members cm
   where cm.clan_id = cid and cm.user_id <> uid;
  return jsonb_build_object('ok', true, 'sent', sent);
end $$;
create or replace function public.clan_set_open(p_open boolean)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if private.my_clan(uid) is null or not private.clan_can(uid,'edit') then
    raise exception 'só líder/conselheiro abre/fecha o clã';
  end if;
  update private.clans set open = coalesce(p_open,false)
   where id = private.my_clan(uid);
  return jsonb_build_object('ok', true, 'open', coalesce(p_open,false));
end $$;
create or replace function public.clan_apply(
  p_tag text, p_message text default '')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); c record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if private.my_clan(uid) is not null then
    raise exception 'você já está num clã';
  end if;
  select * into c from private.clans
   where upper(tag) = upper(btrim(coalesce(p_tag,'')));
  if not found then raise exception 'clã não encontrado'; end if;
  if not c.open then
    raise exception 'clã fechado — só entra por convite';
  end if;
  insert into private.clan_applications(clan_id, user_id, message)
  values (c.id, uid, left(coalesce(p_message,''),500))
  on conflict (clan_id, user_id) do update
    set message = excluded.message, status = 'pending',
        created_ms = private.now_ms();
  perform private.notify(cm.user_id, 'clan_invite', 'Candidatura ao clã',
    (select name from private.players where user_id = uid)
    || ' se candidatou ao clã ' || c.name || ' [' || c.tag || '].')
    from private.clan_members cm
   where cm.clan_id = c.id and cm.role in ('leader','counselor','recruiter');
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.clan_applications_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint := private.my_clan(auth.uid());
begin
  if cid is null or not private.clan_can(uid,'invite') then
    raise exception 'sem permissão p/ ver candidaturas';
  end if;
  return jsonb_build_object('applications', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', a.id,
      'player', (select name from private.players where user_id = a.user_id),
      'message', a.message, 'status', a.status,
      'created_ms', a.created_ms) order by a.created_ms desc)
      from private.clan_applications a where a.clan_id = cid), '[]'::jsonb));
end $$;
create or replace function public.clan_application_decide(
  p_id bigint, p_accept boolean)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); a record;
begin
  if not private.clan_can(uid,'invite') then
    raise exception 'sem permissão p/ decidir candidaturas';
  end if;
  select * into a from private.clan_applications
   where id = p_id and clan_id = private.my_clan(uid)
     and status = 'pending' for update;
  if not found then raise exception 'candidatura inválida'; end if;
  if coalesce(p_accept,false) then
    if private.my_clan(a.user_id) is not null then
      raise exception 'jogador já entrou em outro clã';
    end if;
    if (select count(*) from private.clan_members
         where clan_id = a.clan_id) >= 25 then
      raise exception 'clã cheio (limite 25)';
    end if;
    insert into private.clan_members(clan_id, user_id, role)
    values (a.clan_id, a.user_id, 'member');
    delete from private.clan_invites where user_id = a.user_id;
    update private.clan_applications set status = 'accepted' where id = a.id;
    perform private.notify(a.user_id, 'clan_join', 'Candidatura aceita',
      'Você entrou no clã '
      || (select name || ' [' || tag || ']' from private.clans
           where id = a.clan_id) || '.');
  else
    update private.clan_applications set status = 'rejected' where id = a.id;
    perform private.notify(a.user_id, 'clan_invite', 'Candidatura recusada',
      'Sua candidatura ao clã '
      || (select name || ' [' || tag || ']' from private.clans
           where id = a.clan_id) || ' foi recusada.');
  end if;
  return jsonb_build_object('ok', true, 'accepted', coalesce(p_accept,false));
end $$;
revoke all on function public.claim_create(int,int,text),
  public.claim_list(), public.claim_delete(bigint),
  public.clan_circular(text,text), public.clan_set_open(boolean),
  public.clan_apply(text,text), public.clan_applications_list(),
  public.clan_application_decide(bigint,boolean) from public, anon;
grant execute on function public.claim_create(int,int,text),
  public.claim_list(), public.claim_delete(bigint),
  public.clan_circular(text,text), public.clan_set_open(boolean),
  public.clan_apply(text,text), public.clan_applications_list(),
  public.clan_application_decide(bigint,boolean) to authenticated;

-- ===== fórum: editar post / apagar tópico / marcar lido =====
create table if not exists private.forum_reads(
  user_id uuid not null references private.players(user_id) on delete cascade,
  clan_id bigint not null references private.clans(id) on delete cascade,
  last_ms bigint not null default 0,
  primary key (user_id, clan_id));
alter table private.forum_reads enable row level security;
revoke all on private.forum_reads from public, anon, authenticated;
create or replace function public.forum_post_edit(
  p_post bigint, p_body text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  if char_length(btrim(coalesce(p_body,''))) not between 1 and 2000 then
    raise exception 'post deve ter 1 a 2000 caracteres';
  end if;
  update private.forum_posts set body = btrim(p_body)
   where id = p_post and author = uid;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'post inválido ou não é seu'; end if;
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.forum_topic_delete(p_topic bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); t record;
begin
  select * into t from private.forum_topics where id = p_topic;
  if not found or t.clan_id is distinct from private.my_clan(uid) then
    raise exception 'tópico inválido';
  end if;
  if t.author <> uid and not private.clan_can(uid,'forum') then
    raise exception 'só o autor ou líder/conselheiro apaga o tópico';
  end if;
  delete from private.forum_posts where topic_id = p_topic;
  delete from private.forum_topics where id = p_topic;
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.forum_mark_read() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint := private.my_clan(auth.uid());
begin
  if cid is null then raise exception 'você não está num clã'; end if;
  insert into private.forum_reads(user_id, clan_id, last_ms)
  values (uid, cid, private.now_ms())
  on conflict (user_id, clan_id) do update set last_ms = private.now_ms();
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.forum_post_edit(bigint,text),
  public.forum_topic_delete(bigint), public.forum_mark_read()
  from public, anon;
grant execute on function public.forum_post_edit(bigint,text),
  public.forum_topic_delete(bigint), public.forum_mark_read()
  to authenticated;

-- ===== mensagens: apagar / bloquear / paginar; sino paginar =====
alter table private.messages
  add column if not exists deleted_from boolean not null default false,
  add column if not exists deleted_to boolean not null default false;
create table if not exists private.player_blocks(
  blocker uuid not null references private.players(user_id) on delete cascade,
  blocked uuid not null references private.players(user_id) on delete cascade,
  created_ms bigint not null default private.now_ms(),
  primary key (blocker, blocked));
alter table private.player_blocks enable row level security;
revoke all on private.player_blocks from public, anon, authenticated;
create or replace function public.msg_delete(p_id bigint)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  update private.messages
     set deleted_to = deleted_to or to_user = uid,
         deleted_from = deleted_from or from_user = uid
   where id = p_id and (to_user = uid or from_user = uid);
  get diagnostics n = row_count;
  if n = 0 then raise exception 'mensagem inválida'; end if;
  return jsonb_build_object('ok', true);
end $$;
create or replace function public.player_block(
  p_player text, p_block boolean default true)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); target uuid;
begin
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_player,'')));
  if target is null or target = uid then
    raise exception 'jogador inválido';
  end if;
  if coalesce(p_block,true) then
    insert into private.player_blocks(blocker, blocked)
    values (uid, target) on conflict do nothing;
  else
    delete from private.player_blocks
     where blocker = uid and blocked = target;
  end if;
  return jsonb_build_object('ok', true, 'blocked', coalesce(p_block,true));
end $$;
drop function if exists public.msg_list();
create or replace function public.msg_list(
  p_limit int default 50, p_offset int default 0)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  p_limit := least(100, greatest(1, coalesce(p_limit,50)));
  p_offset := greatest(0, coalesce(p_offset,0));
  return jsonb_build_object(
    'inbox', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'from', (select name from private.players where user_id = m.from_user),
        'subject', m.subject, 'body', m.body, 'read', m.read,
        'created_ms', m.created_ms) order by m.created_ms desc)
      from (select * from private.messages
             where to_user = uid and not deleted_to
             order by created_ms desc limit p_limit offset p_offset) m),
      '[]'::jsonb),
    'sent', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'to', (select name from private.players where user_id = m.to_user),
        'subject', m.subject, 'body', m.body, 'read', m.read,
        'created_ms', m.created_ms) order by m.created_ms desc)
      from (select * from private.messages
             where from_user = uid and not deleted_from
             order by created_ms desc limit p_limit offset p_offset) m),
      '[]'::jsonb),
    'total_inbox', (select count(*) from private.messages
                     where to_user = uid and not deleted_to),
    'unread', (select count(*) from private.messages
                where to_user = uid and not read and not deleted_to),
    'limit', p_limit, 'offset', p_offset);
end $$;
drop function if exists public.notif_list();
create or replace function public.notif_list(
  p_limit int default 50, p_offset int default 0)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  p_limit := least(100, greatest(1, coalesce(p_limit,50)));
  p_offset := greatest(0, coalesce(p_offset,0));
  return jsonb_build_object(
    'notifications', coalesce((select jsonb_agg(to_jsonb(n)
        order by n.at_ms desc)
      from (select id, kind, title, body, at_ms, read
              from private.notifications where account = uid
             order by at_ms desc limit p_limit offset p_offset) n),
      '[]'::jsonb),
    'total', (select count(*) from private.notifications
               where account = uid),
    'unread', (select count(*) from private.notifications
                where account = uid and not read),
    'limit', p_limit, 'offset', p_offset);
end $$;
revoke all on function public.msg_delete(bigint),
  public.player_block(text,boolean), public.msg_list(int,int),
  public.notif_list(int,int) from public, anon;
grant execute on function public.msg_delete(bigint),
  public.player_block(text,boolean), public.msg_list(int,int),
  public.notif_list(int,int) to authenticated;

-- msg_send respeita bloqueio (patch guardado)
do $$
declare def text; a text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'msg_send';
  if def is null then raise exception '027 anchor msg_send: não existe'; end if;
  if position('player_blocks' in def) = 0 then
    a := 'if target = uid then raise exception ''não mande mensagem para si mesmo''; end if;';
    if position(a in def) = 0 then
      raise exception '027 anchor msg-send-block: %', a;
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10)
      || '  if exists (select 1 from private.player_blocks'
      || ' where blocker = target and blocked = uid) then'
      || ' raise exception ''jogador bloqueou suas mensagens''; end if; -- 027'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '027: msg_send respeita bloqueio';
  else raise notice '027: msg_send já respeita bloqueio'; end if;
end $$;

-- ===== dominação / fim de mundo =====
alter table private.game_config
  add column if not exists domination_pct numeric not null default 80,
  add column if not exists domination_days int not null default 3,
  add column if not exists domination_freeze boolean not null default false,
  add column if not exists domination_since_ms bigint,
  add column if not exists domination_leader text,
  add column if not exists winner_label text,
  add column if not exists finished_ms bigint;
create or replace function private.domination_status() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare cfg record; owned int; best_label text; best_n int := 0;
  best_pct numeric := 0; r record; nowm bigint := private.now_ms();
begin
  select * into cfg from private.game_config where id = 1 for update;
  select count(*) into owned from private.villages where owner is not null;
  -- líder: clã com mais aldeias; jogador sem clã conta sozinho
  for r in
    select label, sum(n)::int as n from (
      select coalesce('clan:' || c.tag, 'player:' || p.name) as label,
             count(*) as n
        from private.villages v
        join private.players p on p.user_id = v.owner
        left join private.clan_members cm on cm.user_id = v.owner
        left join private.clans c on c.id = cm.clan_id
       where v.owner is not null
       group by 1) s group by label order by n desc, label limit 1
  loop
    best_label := r.label; best_n := r.n;
  end loop;
  if owned > 0 then best_pct := round(100.0 * best_n / owned, 2); end if;
  if cfg.finished_ms is null then
    if owned > 0 and best_pct >= cfg.domination_pct and (select count(*) from private.players) >= 2 then -- mundo solo não encerra
      if cfg.domination_leader is distinct from best_label
         or cfg.domination_since_ms is null then
        update private.game_config
           set domination_leader = best_label,
               domination_since_ms = nowm where id = 1;
        cfg.domination_leader := best_label;
        cfg.domination_since_ms := nowm;
      elsif nowm - cfg.domination_since_ms
            >= cfg.domination_days::bigint * 86400000 then
        update private.game_config
           set finished_ms = nowm, winner_label = best_label where id = 1;
        cfg.finished_ms := nowm; cfg.winner_label := best_label;
        perform private.notify(p.user_id, 'conquest',
          '🏆 Fim do mundo — dominação',
          best_label || ' sustentou ' || best_pct
          || '% das aldeias por ' || cfg.domination_days
          || ' dia(s) e venceu o mundo.')
          from private.players p;
      end if;
    elsif cfg.domination_since_ms is not null then
      update private.game_config
         set domination_since_ms = null, domination_leader = null
       where id = 1;
      cfg.domination_since_ms := null; cfg.domination_leader := null;
    end if;
  end if;
  return jsonb_build_object(
    'target_pct', cfg.domination_pct, 'days', cfg.domination_days,
    'freeze', cfg.domination_freeze,
    'leader', best_label, 'leader_villages', best_n,
    'player_villages', owned, 'leader_pct', best_pct,
    'since_ms', cfg.domination_since_ms,
    'ends_ms', case when cfg.domination_since_ms is null then null
      else cfg.domination_since_ms
           + cfg.domination_days::bigint * 86400000 end,
    'finished_ms', cfg.finished_ms, 'winner', cfg.winner_label);
end $$;
revoke all on function private.domination_status()
  from public, anon, authenticated;

-- attack_guard ganha o freeze pós-fim (base 024)
create or replace function private.attack_guard(
  p_uid uuid, p_pop_village bigint, p_target_owner uuid,
  p_kind text, p_troops jsonb)
returns void language plpgsql security definer
set search_path = private, public as $$
declare troop_pop int; need int; vdata jsonb;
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

-- ===== rankings com dominação/recordes + busca de jogador =====
create or replace function public.get_rankings() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); owned int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select count(*) into owned from private.villages where owner is not null;
  return jsonb_build_object(
    'world', jsonb_build_object(
      'player_villages', owned,
      'players', (select count(*) from private.players),
      'clans', (select count(*) from private.clans),
      'domination', private.domination_status(),
      'records', jsonb_build_object(
        'biggest_village', (select jsonb_build_object(
            'name', v.name, 'x', v.x, 'y', v.y,
            'owner', (select name from private.players
                       where user_id = v.owner),
            'points', private.village_points(v.data))
          from private.villages v where v.owner is not null
         order by private.village_points(v.data) desc limit 1),
        'most_villages', (select jsonb_build_object(
            'player', p.name, 'villages', count(v.id))
          from private.players p
          left join private.villages v on v.owner = p.user_id
         group by p.name order by count(v.id) desc, p.name limit 1),
        'top_od', (select jsonb_build_object(
            'player', name, 'od_total', od_atk + od_def)
          from private.players order by od_atk + od_def desc, name
          limit 1))),
    'players', coalesce((select jsonb_agg(row_to_json(r)::jsonb
        order by r.points desc, r.name)
      from (select p.name,
              (select c.tag from private.clan_members cm
                 join private.clans c on c.id = cm.clan_id
                where cm.user_id = p.user_id) as clan_tag,
              (select count(*) from private.villages v
                where v.owner = p.user_id) as villages,
              coalesce((select sum(private.village_points(v.data))
                          from private.villages v
                         where v.owner = p.user_id),0) as points,
              p.od_atk, p.od_def, (p.od_atk + p.od_def) as od_total,
              private.is_protected(p.user_id) as protected,
              case when owned > 0 then round(100.0 *
                (select count(*) from private.villages v
                  where v.owner = p.user_id) / owned, 2) else 0 end
                as domination_pct,
              p.name = (select name from private.players where user_id = uid)
                as me
              from private.players p) r), '[]'::jsonb),
    'clans', coalesce((select jsonb_agg(row_to_json(r)::jsonb
        order by r.points desc, r.name)
      from (select c.name, c.tag, c.description, c.open,
              (select count(*) from private.clan_members m
                where m.clan_id = c.id) as members,
              (select count(*) from private.villages v
                 join private.clan_members m on m.user_id = v.owner
                where m.clan_id = c.id) as villages,
              coalesce((select sum(private.village_points(v.data))
                          from private.villages v
                          join private.clan_members m on m.user_id = v.owner
                         where m.clan_id = c.id),0) as points,
              coalesce((select sum(p.od_atk) from private.players p
                          join private.clan_members m on m.user_id = p.user_id
                         where m.clan_id = c.id),0) as od_atk,
              coalesce((select sum(p.od_def) from private.players p
                          join private.clan_members m on m.user_id = p.user_id
                         where m.clan_id = c.id),0) as od_def,
              case when owned > 0 then round(100.0 *
                (select count(*) from private.villages v
                   join private.clan_members m on m.user_id = v.owner
                  where m.clan_id = c.id) / owned, 2) else 0 end
                as domination_pct,
              c.id = private.my_clan(uid) as mine
              from private.clans c) r), '[]'::jsonb));
end $$;
create or replace function public.player_search(p_q text default '')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  return jsonb_build_object('players', coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', p.name,
      'clan_tag', (select c.tag from private.clan_members cm
                     join private.clans c on c.id = cm.clan_id
                    where cm.user_id = p.user_id),
      'villages', (select count(*) from private.villages v
                    where v.owner = p.user_id),
      'points', coalesce((select sum(private.village_points(v.data))
                            from private.villages v
                           where v.owner = p.user_id),0),
      'protected', private.is_protected(p.user_id))
      order by p.name)
      from private.players p
     where p.name ilike '%' || btrim(coalesce(p_q,'')) || '%'
     limit 50), '[]'::jsonb));
end $$;
revoke all on function public.get_rankings(), public.player_search(text)
  from public, anon;
grant execute on function public.get_rankings(), public.player_search(text)
  to authenticated;

-- ===== get_state: dominação + badges + total de relatórios =====
do $$
declare def text; a text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '027 anchor get_state: não existe'; end if;
  if position('''badges''' in def) > 0 then
    raise notice '027: get_state já tem badges/dominação';
    return;
  end if;
  a := '''population'',';
  if position(a in def) = 0 then
    raise exception '027 anchor get_state-population: %', a;
  end if;
  def := substring(def from 1 for position(a in def) - 1)
    || '''domination'', private.domination_status(), '
    || '''reports_total'', (select count(*) from private.reports '
    || 'where account = uid), '
    || '''badges'', jsonb_build_object('
    || '''clan_invites'', (select count(*) from private.clan_invites '
    || 'where user_id = uid), '
    || '''clan_applications'', case when private.clan_can(uid,''invite'') '
    || 'then (select count(*) from private.clan_applications '
    || 'where clan_id = private.my_clan(uid) and status = ''pending'') '
    || 'else 0 end, '
    || '''forum_unread'', (select count(*) from private.forum_posts fp '
    || 'join private.forum_topics ft on ft.id = fp.topic_id '
    || 'where ft.clan_id = private.my_clan(uid) and fp.author <> uid '
    || 'and fp.created_ms > coalesce((select last_ms '
    || 'from private.forum_reads where user_id = uid '
    || 'and clan_id = private.my_clan(uid)),0)), '
    || '''market_offers'', (select count(*) from private.market_offers '
    || 'where status = ''open'' and owner <> uid), '
    || '''claims'', (select count(*) from private.clan_claims '
    || 'where clan_id = private.my_clan(uid))), '
    || substring(def from position(a in def));
  execute def;
  raise notice '027: get_state com dominação/badges';
end $$;

-- ===== etiquetar incoming (auditoria) =====
create table if not exists private.march_labels(
  march_id bigint not null references private.marches(id) on delete cascade,
  account uuid not null references private.players(user_id) on delete cascade,
  label text not null check (char_length(label) between 1 and 60),
  primary key (march_id, account));
alter table private.march_labels enable row level security;
revoke all on private.march_labels from public, anon, authenticated;
create or replace function public.incoming_label(
  p_march bigint, p_label text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if not exists (select 1 from private.marches m
                   join private.villages tv on tv.id = m.to_v
                  where m.id = p_march and tv.owner = uid and not m.done) then
    raise exception 'marcha incoming inválida';
  end if;
  if btrim(coalesce(p_label,'')) = '' then
    delete from private.march_labels
     where march_id = p_march and account = uid;
  else
    insert into private.march_labels(march_id, account, label)
    values (p_march, uid, left(btrim(p_label),60))
    on conflict (march_id, account) do update set label = excluded.label;
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.incoming_label(bigint,text) from public, anon;
grant execute on function public.incoming_label(bigint,text) to authenticated;
-- incoming_marches (base 009) + etiqueta do defensor
create or replace function private.incoming_marches(p_uid uuid) returns jsonb
language sql stable security definer set search_path = private, public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'kind', m.kind,
      'from_v', m.from_v, 'to_v', m.to_v,
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'from_name', fv.name, 'to_name', tv.name,
      'from_owner', p.name,
      'label', (select label from private.march_labels
                 where march_id = m.id and account = p_uid),
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms)
    order by m.arrive_ms), '[]'::jsonb)
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  left join private.players p on p.user_id = m.owner
  where not m.done
    and m.kind in ('attack','support')
    and m.owner is not null and m.owner <> p_uid
    and tv.owner = p_uid;
$$;
revoke all on function private.incoming_marches(uuid)
  from public, anon, authenticated;
