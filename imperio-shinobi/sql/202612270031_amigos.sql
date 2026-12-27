-- Império Shinobi — migração 031: amigos (lista, pedidos, remover)
-- Estilo TW: buscar jogador, enviar pedido, aceitar/recusar,
-- lista com online/último acesso/pontos/aldeias/clã, remover,
-- cancelar pedido enviado. Amizade é mútua (uma linha por par).
-- Online = last_seen_ms (028) nos últimos 10 min; último acesso
-- só é exposto entre amigos/pedidos (não na busca pública).
-- Bloqueio de mensagens (027) também barra pedido de amizade.
-- Idempotente; aplicar depois da 030. Backup antes (pai).

create table if not exists private.friendships (
  requester uuid not null references private.players(user_id) on delete cascade,
  addressee uuid not null references private.players(user_id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted')),
  created_ms bigint not null,
  responded_ms bigint,
  primary key (requester, addressee),
  check (requester <> addressee)
);
create unique index if not exists friendships_pair_idx
  on private.friendships (least(requester,addressee), greatest(requester,addressee));
alter table private.friendships enable row level security;
revoke all on private.friendships from public, anon, authenticated;

-- bloco de um jogador p/ lista/pedidos (com último acesso)
create or replace function private.friend_row(p_uid uuid, p_other uuid,
  p_status text, p_dir text, p_created bigint)
returns jsonb language sql stable security definer
set search_path = private, public as $$
  select jsonb_build_object(
    'name', p.name,
    'status', p_status,
    'direction', p_dir,
    'created_ms', p_created,
    'clan_tag', (select c.tag from private.clan_members cm
                   join private.clans c on c.id = cm.clan_id
                  where cm.user_id = p.user_id),
    'villages', (select count(*) from private.villages v where v.owner = p.user_id),
    'points', private.player_points(p.user_id),
    'online', coalesce(p.last_seen_ms,0) > private.now_ms() - 600000,
    'last_seen_ms', p.last_seen_ms,
    'protected', private.is_protected(p.user_id))
  from private.players p where p.user_id = p_other $$;
revoke all on function private.friend_row(uuid,uuid,text,text,bigint)
  from public, anon, authenticated;

create or replace function public.friends_list()
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.account_touch(uid);
  return jsonb_build_object(
    'friends', coalesce((select jsonb_agg(r order by (r->>'online')::boolean desc, r->>'name')
      from (select private.friend_row(uid,
              case when f.requester = uid then f.addressee else f.requester end,
              'accepted', 'friend', f.created_ms) as r
            from private.friendships f
            where f.status = 'accepted' and uid in (f.requester, f.addressee)) s), '[]'::jsonb),
    'incoming', coalesce((select jsonb_agg(r order by (r->>'created_ms')::bigint)
      from (select private.friend_row(uid, f.requester, 'pending', 'incoming', f.created_ms) as r
            from private.friendships f
            where f.status = 'pending' and f.addressee = uid) s), '[]'::jsonb),
    'outgoing', coalesce((select jsonb_agg(r order by (r->>'created_ms')::bigint)
      from (select private.friend_row(uid, f.addressee, 'pending', 'outgoing', f.created_ms) as r
            from private.friendships f
            where f.status = 'pending' and f.requester = uid) s), '[]'::jsonb));
end $$;

-- busca p/ adicionar: nome parcial, com relação atual; sem last_seen
create or replace function public.friend_search(p_q text default '')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); q text := btrim(coalesce(p_q,''));
begin
  if uid is null then raise exception 'não autenticado'; end if;
  return jsonb_build_object('players', coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', p.name,
      'clan_tag', (select c.tag from private.clan_members cm
                     join private.clans c on c.id = cm.clan_id
                    where cm.user_id = p.user_id),
      'villages', (select count(*) from private.villages v where v.owner = p.user_id),
      'points', private.player_points(p.user_id),
      'relation', case
        when f.status = 'accepted' then 'friend'
        when f.status = 'pending' and f.requester = uid then 'outgoing'
        when f.status = 'pending' then 'incoming'
        else 'none' end)
      order by p.name)
    from private.players p
    left join private.friendships f
      on (f.requester = uid and f.addressee = p.user_id)
      or (f.addressee = uid and f.requester = p.user_id)
   where p.user_id <> uid
     and (q = '' or p.name ilike '%' || q || '%')
   limit 50), '[]'::jsonb));
end $$;

create or replace function public.friend_request(p_name text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); target uuid; me text; f record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_name,'')));
  if target is null then raise exception 'jogador não encontrado: %', p_name; end if;
  if target = uid then raise exception 'você não pode adicionar a si mesmo'; end if;
  if exists (select 1 from private.player_blocks
              where (blocker = target and blocked = uid)
                 or (blocker = uid and blocked = target)) then
    raise exception 'não é possível enviar pedido para este jogador';
  end if;
  select * into f from private.friendships
   where (requester = uid and addressee = target)
      or (requester = target and addressee = uid);
  if found then
    if f.status = 'accepted' then raise exception 'vocês já são amigos'; end if;
    if f.requester = uid then raise exception 'pedido já enviado, aguardando resposta'; end if;
    -- ele já tinha pedido: enviar de volta aceita os dois
    update private.friendships set status = 'accepted',
      responded_ms = private.now_ms()
     where requester = target and addressee = uid;
    select name into me from private.players where user_id = uid;
    perform private.notify(target, 'friend', '🤝 Pedido de amizade aceito',
      me || ' aceitou seu pedido de amizade.');
    return jsonb_build_object('ok', true, 'status', 'accepted');
  end if;
  insert into private.friendships(requester, addressee, status, created_ms)
  values (uid, target, 'pending', private.now_ms());
  select name into me from private.players where user_id = uid;
  perform private.notify(target, 'friend', '🤝 Pedido de amizade',
    me || ' quer ser seu amigo. Aceite ou recuse na tela Amigos.');
  return jsonb_build_object('ok', true, 'status', 'pending');
end $$;

create or replace function public.friend_respond(p_name text, p_accept boolean)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); target uuid; me text;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_name,'')));
  if target is null then raise exception 'jogador não encontrado: %', p_name; end if;
  if not exists (select 1 from private.friendships
                  where requester = target and addressee = uid
                    and status = 'pending') then
    raise exception 'não há pedido pendente deste jogador';
  end if;
  select name into me from private.players where user_id = uid;
  if coalesce(p_accept,false) then
    update private.friendships set status = 'accepted',
      responded_ms = private.now_ms()
     where requester = target and addressee = uid;
    perform private.notify(target, 'friend', '🤝 Pedido de amizade aceito',
      me || ' aceitou seu pedido de amizade.');
    return jsonb_build_object('ok', true, 'status', 'accepted');
  else
    delete from private.friendships
     where requester = target and addressee = uid;
    return jsonb_build_object('ok', true, 'status', 'declined');
  end if;
end $$;

-- remover amigo ou cancelar pedido enviado (mesma operação)
create or replace function public.friend_remove(p_name text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); target uuid; n int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_name,'')));
  if target is null then raise exception 'jogador não encontrado: %', p_name; end if;
  delete from private.friendships
   where (requester = uid and addressee = target)
      or (requester = target and addressee = uid
          and status = 'accepted');
  get diagnostics n = row_count;
  if n = 0 then raise exception 'vocês não são amigos nem há pedido seu pendente'; end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.friends_list(), public.friend_search(text),
  public.friend_request(text), public.friend_respond(text,boolean),
  public.friend_remove(text) from public, anon;
grant execute on function public.friends_list(), public.friend_search(text),
  public.friend_request(text), public.friend_respond(text,boolean),
  public.friend_remove(text) to authenticated;

-- badge de pedidos recebidos no get_state.badges
do $$
declare def text; a text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '031 anchor get_state: não existe'; end if;
  if position('friend_requests' in def) > 0 then
    raise notice '031: get_state já tem friend_requests'; return;
  end if;
  a := '''market_offers'',';
  if position(a in def) = 0 then
    raise exception '031 anchor get_state-badges: %', a;
  end if;
  def := substring(def from 1 for position(a in def) - 1)
    || '''friend_requests'', (select count(*) from private.friendships '
    || 'where addressee = uid and status = ''pending''), '
    || substring(def from position(a in def));
  execute def;
  raise notice '031: get_state badges com friend_requests';
end $$;
