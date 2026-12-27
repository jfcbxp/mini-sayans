-- Império Shinobi — migração 011: clã + fórum do clã + mensagens + diplomacia
-- Tabelas private com RLS e revoke total: cliente só acessa via RPCs
-- security definer validadas por auth.uid(). Limite do clã: 25 membros.
-- Cargos: leader/member. Líder expulsa, transfere liderança, fixa tópico,
-- apaga qualquer post e define diplomacia. get_state ganha unread_msgs
-- e clan_id. Não altera dados existentes.

create table if not exists private.clans(
  id bigint generated always as identity primary key,
  name text not null unique check (char_length(btrim(name)) between 2 and 32),
  tag text not null unique check (tag ~ '^[A-Za-z0-9]{2,6}$'),
  created_ms bigint not null default private.now_ms());
create table if not exists private.clan_members(
  clan_id bigint not null references private.clans(id) on delete cascade,
  user_id uuid not null unique references private.players(user_id) on delete cascade,
  role text not null default 'member' check (role in ('leader','member')),
  joined_ms bigint not null default private.now_ms(),
  primary key (clan_id, user_id));
create table if not exists private.clan_invites(
  id bigint generated always as identity primary key,
  clan_id bigint not null references private.clans(id) on delete cascade,
  user_id uuid not null references private.players(user_id) on delete cascade,
  invited_by uuid not null references private.players(user_id) on delete cascade,
  created_ms bigint not null default private.now_ms(),
  unique (clan_id, user_id));
create table if not exists private.forum_topics(
  id bigint generated always as identity primary key,
  clan_id bigint not null references private.clans(id) on delete cascade,
  author uuid not null references private.players(user_id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  pinned boolean not null default false,
  created_ms bigint not null default private.now_ms());
create table if not exists private.forum_posts(
  id bigint generated always as identity primary key,
  topic_id bigint not null references private.forum_topics(id) on delete cascade,
  author uuid not null references private.players(user_id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_ms bigint not null default private.now_ms());
create table if not exists private.messages(
  id bigint generated always as identity primary key,
  from_user uuid not null references private.players(user_id) on delete cascade,
  to_user uuid not null references private.players(user_id) on delete cascade,
  subject text not null default '' check (char_length(subject) <= 80),
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  read boolean not null default false,
  created_ms bigint not null default private.now_ms());
create table if not exists private.clan_diplomacy(
  clan_id bigint not null references private.clans(id) on delete cascade,
  other_tag text not null check (other_tag ~ '^[A-Za-z0-9]{2,6}$'),
  relation text not null check (relation in ('ally','nap','enemy')),
  primary key (clan_id, other_tag));

alter table private.clans enable row level security;
alter table private.clan_members enable row level security;
alter table private.clan_invites enable row level security;
alter table private.forum_topics enable row level security;
alter table private.forum_posts enable row level security;
alter table private.messages enable row level security;
alter table private.clan_diplomacy enable row level security;
revoke all on private.clans, private.clan_members, private.clan_invites,
  private.forum_topics, private.forum_posts, private.messages,
  private.clan_diplomacy from public, anon, authenticated;

-- ===== helpers =====
create or replace function private.my_clan(p_uid uuid) returns bigint
language sql stable security definer set search_path = private, public as $$
  select clan_id from private.clan_members where user_id = p_uid $$;
create or replace function private.my_role(p_uid uuid) returns text
language sql stable security definer set search_path = private, public as $$
  select role from private.clan_members where user_id = p_uid $$;
revoke all on function private.my_clan(uuid), private.my_role(uuid)
  from public, anon, authenticated;

-- ===== clã =====
create or replace function public.clan_create(p_name text, p_tag text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if not exists (select 1 from private.players where user_id = uid) then
    raise exception 'entre no mundo primeiro'; end if;
  if private.my_clan(uid) is not null then raise exception 'você já está num clã'; end if;
  if char_length(btrim(coalesce(p_name,''))) not between 2 and 32 then
    raise exception 'nome do clã deve ter 2 a 32 caracteres'; end if;
  if coalesce(p_tag,'') !~ '^[A-Za-z0-9]{2,6}$' then
    raise exception 'tag deve ter 2 a 6 letras/números'; end if;
  insert into private.clans(name, tag) values (btrim(p_name), upper(p_tag))
    returning id into cid;
  insert into private.clan_members(clan_id, user_id, role) values (cid, uid, 'leader');
  delete from private.clan_invites where user_id = uid;
  return jsonb_build_object('ok', true, 'clan_id', cid);
exception when unique_violation then
  raise exception 'já existe clã com esse nome ou tag';
end $$;

create or replace function public.clan_invite(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  if private.my_role(uid) <> 'leader' then
    raise exception 'só o líder convida'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_player,'')));
  if target is null then raise exception 'jogador não encontrado'; end if;
  if private.my_clan(target) is not null then
    raise exception 'esse jogador já está num clã'; end if;
  if (select count(*) from private.clan_members where clan_id = cid) >= 25 then
    raise exception 'clã cheio (limite 25)'; end if;
  insert into private.clan_invites(clan_id, user_id, invited_by)
    values (cid, target, uid)
    on conflict (clan_id, user_id) do nothing;
  perform private.notify(target, 'clan_invite', 'Convite de clã',
    'Você foi convidado para o clã ' ||
    (select name || ' [' || tag || ']' from private.clans where id = cid) ||
    '. Veja na tela Clã.');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_invite_respond(p_invite bigint, p_accept boolean)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); inv record;
begin
  select * into inv from private.clan_invites
   where id = p_invite and user_id = uid for update;
  if not found then raise exception 'convite inválido'; end if;
  delete from private.clan_invites where id = inv.id;
  if not coalesce(p_accept,false) then
    return jsonb_build_object('ok', true, 'accepted', false); end if;
  if private.my_clan(uid) is not null then raise exception 'você já está num clã'; end if;
  if (select count(*) from private.clan_members where clan_id = inv.clan_id) >= 25 then
    raise exception 'clã cheio (limite 25)'; end if;
  insert into private.clan_members(clan_id, user_id, role)
    values (inv.clan_id, uid, 'member');
  perform private.notify(
    (select user_id from private.clan_members
      where clan_id = inv.clan_id and role = 'leader'),
    'clan_join', 'Novo membro no clã',
    (select name from private.players where user_id = uid) ||
    ' entrou no clã.');
  delete from private.clan_invites where user_id = uid;
  return jsonb_build_object('ok', true, 'accepted', true, 'clan_id', inv.clan_id);
end $$;

create or replace function public.clan_leave() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; n int;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  select count(*) into n from private.clan_members where clan_id = cid;
  if private.my_role(uid) = 'leader' and n > 1 then
    raise exception 'transfira a liderança antes de sair'; end if;
  delete from private.clan_members where user_id = uid;
  if n = 1 then delete from private.clans where id = cid; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_kick(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder expulsa'; end if;
  select p.user_id into target from private.players p
    join private.clan_members m on m.user_id = p.user_id and m.clan_id = cid
   where lower(p.name) = lower(btrim(coalesce(p_player,'')));
  if target is null then raise exception 'membro não encontrado'; end if;
  if target = uid then raise exception 'você não pode expulsar a si mesmo'; end if;
  delete from private.clan_members where user_id = target;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_transfer(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder transfere a liderança'; end if;
  select p.user_id into target from private.players p
    join private.clan_members m on m.user_id = p.user_id and m.clan_id = cid
   where lower(p.name) = lower(btrim(coalesce(p_player,'')));
  if target is null or target = uid then raise exception 'membro inválido'; end if;
  update private.clan_members set role = 'member' where user_id = uid;
  update private.clan_members set role = 'leader' where user_id = target;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_set_diplomacy(p_tag text, p_relation text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder define diplomacia'; end if;
  if coalesce(p_tag,'') !~ '^[A-Za-z0-9]{2,6}$' then
    raise exception 'tag inválida'; end if;
  if p_relation = 'none' then
    delete from private.clan_diplomacy
     where clan_id = cid and other_tag = upper(p_tag);
  elsif p_relation in ('ally','nap','enemy') then
    insert into private.clan_diplomacy(clan_id, other_tag, relation)
      values (cid, upper(p_tag), p_relation)
      on conflict (clan_id, other_tag) do update set relation = excluded.relation;
  else raise exception 'relação inválida'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.get_clan() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  cid := private.my_clan(uid);
  return jsonb_build_object(
    'clan', (select to_jsonb(c) from private.clans c where c.id = cid),
    'my_role', private.my_role(uid),
    'members', coalesce((select jsonb_agg(jsonb_build_object(
        'name', p.name, 'role', m.role, 'joined_ms', m.joined_ms,
        'villages', (select count(*) from private.villages v where v.owner = p.user_id),
        'points', coalesce((select sum(private.village_points(v.data))
                              from private.villages v where v.owner = p.user_id),0),
        'village', (select v.name || ' ' || v.x || '|' || v.y
                      from private.villages v where v.owner = p.user_id
                     order by v.id limit 1))
        order by case m.role when 'leader' then 0 else 1 end, p.name)
      from private.clan_members m join private.players p on p.user_id = m.user_id
     where m.clan_id = cid), '[]'::jsonb),
    'invites', coalesce((select jsonb_agg(jsonb_build_object(
        'id', i.id, 'clan_name', c.name, 'clan_tag', c.tag,
        'from', (select name from private.players where user_id = i.invited_by),
        'created_ms', i.created_ms) order by i.created_ms desc)
      from private.clan_invites i join private.clans c on c.id = i.clan_id
     where i.user_id = uid), '[]'::jsonb),
    'diplomacy', coalesce((select jsonb_agg(to_jsonb(d) order by d.other_tag)
      from private.clan_diplomacy d where d.clan_id = cid), '[]'::jsonb),
    'clans', coalesce((select jsonb_agg(jsonb_build_object(
        'name', c.name, 'tag', c.tag,
        'members', (select count(*) from private.clan_members m where m.clan_id = c.id))
        order by c.name) from private.clans c), '[]'::jsonb));
end $$;

-- ===== fórum do clã =====
create or replace function public.forum_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  return jsonb_build_object('my_role', private.my_role(uid),
    'me', (select name from private.players where user_id = uid),
    'topics', coalesce((select jsonb_agg(jsonb_build_object(
        'id', t.id, 'title', t.title, 'pinned', t.pinned,
        'author', (select name from private.players where user_id = t.author),
        'created_ms', t.created_ms,
        'posts', coalesce((select jsonb_agg(jsonb_build_object(
            'id', fp.id, 'body', fp.body, 'created_ms', fp.created_ms,
            'author', (select name from private.players where user_id = fp.author))
            order by fp.created_ms)
          from private.forum_posts fp where fp.topic_id = t.id), '[]'::jsonb))
        order by t.pinned desc, t.created_ms desc)
      from private.forum_topics t where t.clan_id = cid), '[]'::jsonb));
end $$;

create or replace function public.forum_topic_create(p_title text, p_body text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; tid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  if char_length(btrim(coalesce(p_title,''))) not between 2 and 80 then
    raise exception 'título deve ter 2 a 80 caracteres'; end if;
  if char_length(btrim(coalesce(p_body,''))) not between 1 and 2000 then
    raise exception 'texto deve ter 1 a 2000 caracteres'; end if;
  insert into private.forum_topics(clan_id, author, title)
    values (cid, uid, btrim(p_title)) returning id into tid;
  insert into private.forum_posts(topic_id, author, body)
    values (tid, uid, btrim(p_body));
  return jsonb_build_object('ok', true, 'topic_id', tid);
end $$;

create or replace function public.forum_post_create(p_topic bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  if char_length(btrim(coalesce(p_body,''))) not between 1 and 2000 then
    raise exception 'texto deve ter 1 a 2000 caracteres'; end if;
  if not exists (select 1 from private.forum_topics
                  where id = p_topic and clan_id = cid) then
    raise exception 'tópico inválido'; end if;
  insert into private.forum_posts(topic_id, author, body)
    values (p_topic, uid, btrim(p_body));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.forum_topic_pin(p_topic bigint, p_pinned boolean)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder fixa tópico'; end if;
  update private.forum_topics set pinned = coalesce(p_pinned,false)
   where id = p_topic and clan_id = cid;
  if not found then raise exception 'tópico inválido'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.forum_post_delete(p_post bigint) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; post record;
begin
  cid := private.my_clan(uid);
  select fp.*, t.clan_id into post from private.forum_posts fp
    join private.forum_topics t on t.id = fp.topic_id where fp.id = p_post;
  if not found or post.clan_id is distinct from cid then
    raise exception 'post inválido'; end if;
  if post.author <> uid and private.my_role(uid) <> 'leader' then
    raise exception 'você só apaga os próprios posts'; end if;
  delete from private.forum_posts where id = p_post;
  return jsonb_build_object('ok', true);
end $$;

-- ===== mensagens =====
create or replace function public.msg_send(p_to text, p_subject text, p_body text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); target uuid;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_to,'')));
  if target is null then raise exception 'jogador não encontrado'; end if;
  if target = uid then raise exception 'não mande mensagem para si mesmo'; end if;
  if char_length(btrim(coalesce(p_body,''))) not between 1 and 2000 then
    raise exception 'mensagem deve ter 1 a 2000 caracteres'; end if;
  insert into private.messages(from_user, to_user, subject, body)
    values (uid, target, left(btrim(coalesce(p_subject,'')),80), btrim(p_body));
  perform private.notify(target, 'message', 'Mensagem nova',
    (select name from private.players where user_id = uid) ||
    ' mandou uma mensagem' ||
    case when btrim(coalesce(p_subject,'')) <> ''
         then ': ' || left(btrim(p_subject),80) else '.' end);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.msg_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  return jsonb_build_object(
    'inbox', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'from', (select name from private.players where user_id = m.from_user),
        'subject', m.subject, 'body', m.body, 'read', m.read,
        'created_ms', m.created_ms) order by m.created_ms desc)
      from (select * from private.messages where to_user = uid
             order by created_ms desc limit 50) m), '[]'::jsonb),
    'sent', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'to', (select name from private.players where user_id = m.to_user),
        'subject', m.subject, 'body', m.body, 'read', m.read,
        'created_ms', m.created_ms) order by m.created_ms desc)
      from (select * from private.messages where from_user = uid
             order by created_ms desc limit 50) m), '[]'::jsonb),
    'unread', (select count(*) from private.messages
                where to_user = uid and not read));
end $$;

create or replace function public.msg_mark_read(p_id bigint) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  update private.messages set read = true where id = p_id and to_user = uid;
  return jsonb_build_object('ok', true,
    'unread', (select count(*) from private.messages
                where to_user = uid and not read));
end $$;

-- ===== get_state: base 010 + unread_msgs/clan_id =====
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
    'unread_msgs', (select count(*) from private.messages
                     where to_user = uid and not read),
    'clan_id', private.my_clan(uid),
    'unread_notifs', (select count(*) from private.notifications
                     where account = uid and not read),
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
end $$;

revoke all on function public.clan_create(text,text), public.clan_invite(text),
  public.clan_invite_respond(bigint,boolean), public.clan_leave(),
  public.clan_kick(text), public.clan_transfer(text),
  public.clan_set_diplomacy(text,text), public.get_clan(),
  public.forum_list(), public.forum_topic_create(text,text),
  public.forum_post_create(bigint,text), public.forum_topic_pin(bigint,boolean),
  public.forum_post_delete(bigint), public.msg_send(text,text,text),
  public.msg_list(), public.msg_mark_read(bigint), public.get_state()
  from public, anon;
grant execute on function public.clan_create(text,text), public.clan_invite(text),
  public.clan_invite_respond(bigint,boolean), public.clan_leave(),
  public.clan_kick(text), public.clan_transfer(text),
  public.clan_set_diplomacy(text,text), public.get_clan(),
  public.forum_list(), public.forum_topic_create(text,text),
  public.forum_post_create(bigint,text), public.forum_topic_pin(bigint,boolean),
  public.forum_post_delete(bigint), public.msg_send(text,text,text),
  public.msg_list(), public.msg_mark_read(bigint), public.get_state()
  to authenticated;

-- ===== notificações (sino 🔔 dentro do jogo; push só no Godot futuro) =====
create table if not exists private.notifications(
  id bigint generated always as identity primary key,
  account uuid not null references private.players(user_id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null default '',
  at_ms bigint not null default private.now_ms(),
  read boolean not null default false);
alter table private.notifications enable row level security;
revoke all on private.notifications from public, anon, authenticated;

create or replace function private.notify(acc uuid, p_kind text, p_title text, p_body text)
returns void language sql security definer set search_path = private, public as $$
  insert into private.notifications(account, kind, title, body)
  select acc, p_kind, p_title, coalesce(p_body,'') where acc is not null $$;
revoke all on function private.notify(uuid,text,text,text)
  from public, anon, authenticated;

-- Todo relatório vira também notificação no sino (batalha vitória/derrota/
-- defesa, apoio chegou, espionagem, ANBU capturou, Hokage caiu/defendeu).
create or replace function private.report(acc uuid, title text, body text)
returns void language plpgsql security definer set search_path = private, public as $$
begin
  if acc is null then return; end if;
  insert into private.reports(account, at_ms, title, body)
    values (acc, private.now_ms(), title, body);
  perform private.notify(acc,
    case when title ilike '%vitória%' or title ilike '%defesa venceu%' then 'battle_win'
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
    case when title ilike '%vitória%' or title ilike '%defesa venceu%' then 'battle_win'
         when title ilike '%derrota%' or title ilike '%atacada%' then 'battle_loss'
         when title ilike '%apoio%' then 'support'
         when title ilike '%espi%' or title ilike '%anbu%' then 'spy'
         when title ilike '%hokage%' then 'leader'
         else 'report' end,
    title, body);
end $$;
revoke all on function private.report(uuid,text,text),
  private.report(uuid,text,text,jsonb) from public, anon, authenticated;

create or replace function public.notif_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  return jsonb_build_object(
    'notifications', coalesce((select jsonb_agg(to_jsonb(n) order by n.at_ms desc)
      from (select id, kind, title, body, at_ms, read from private.notifications
             where account = uid order by at_ms desc limit 50) n), '[]'::jsonb),
    'unread', (select count(*) from private.notifications
                where account = uid and not read));
end $$;

-- p_id null = marcar todas
create or replace function public.notif_mark_read(p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  update private.notifications set read = true
   where account = uid and (p_id is null or id = p_id);
  return jsonb_build_object('ok', true,
    'unread', (select count(*) from private.notifications
                where account = uid and not read));
end $$;

-- march (base 010) + notifica defensor de ataque a caminho (sem tropas)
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

revoke all on function public.notif_list(), public.notif_mark_read(bigint),
  public.march(bigint,int,int,text,jsonb,boolean) from public, anon;
grant execute on function public.notif_list(), public.notif_mark_read(bigint),
  public.march(bigint,int,int,text,jsonb,boolean) to authenticated;
