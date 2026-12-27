-- Império Shinobi — migração 030: push real FCM (Firebase Spark, grátis)
-- Aplicar DEPOIS de backup do mundo. SQL também em imperio-shinobi/sql/.
-- App Android registra o token FCM (RPC register_push_token, sessão do
-- jogo). Toda notificação do sino (private.notifications) de tipos
-- relevantes vira item em private.push_queue SE o jogador tiver token;
-- a Edge Function push-fcm drena a fila e envia via FCM HTTP v1.
-- Ataque incoming, mensagem, relatório/batalha e conquista já nascem
-- como notify() no servidor — nenhum sistema precisa mudar.
-- Segredo da service account NUNCA aqui nem no GitHub: só nas secrets
-- da Edge Function no Supabase (FCM_SERVICE_ACCOUNT_JSON).

create table if not exists private.push_tokens (
  user_id uuid not null references private.players(user_id) on delete cascade,
  token text not null,
  platform text not null default 'android',
  updated_ms bigint not null,
  primary key (user_id, token)
);
alter table private.push_tokens enable row level security;
revoke all on private.push_tokens from public, anon, authenticated;

create table if not exists private.push_queue (
  id bigint generated always as identity primary key,
  user_id uuid not null references private.players(user_id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null default '',
  created_ms bigint not null default private.now_ms(),
  sent_ms bigint,
  attempts int not null default 0
);
create index if not exists push_queue_pending_idx
  on private.push_queue (id) where sent_ms is null;
alter table private.push_queue enable row level security;
revoke all on private.push_queue from public, anon, authenticated;

create or replace function public.register_push_token(
  p_token text, p_platform text default 'android')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if p_token is null or length(p_token) < 10 then
    raise exception 'token inválido';
  end if;
  insert into private.push_tokens (user_id, token, platform, updated_ms)
  values (uid, p_token, coalesce(p_platform,'android'), private.now_ms())
  on conflict (user_id, token)
  do update set platform = excluded.platform,
                updated_ms = excluded.updated_ms;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.unregister_push_token(p_token text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  delete from private.push_tokens where user_id = uid and token = p_token;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.register_push_token(text,text),
  public.unregister_push_token(text) from public, anon;
grant execute on function public.register_push_token(text,text),
  public.unregister_push_token(text) to authenticated;

-- Sino -> fila de push (só tipos que merecem acordar o celular)
create or replace function private.push_enqueue()
returns trigger language plpgsql security definer
set search_path = private, public as $$
begin
  if new.kind in ('attack_incoming','message','report','battle_win',
                  'battle_loss','conquest','clan_invite','support')
     and exists (select 1 from private.push_tokens
                  where user_id = new.account) then
    insert into private.push_queue(user_id, kind, title, body)
    values (new.account, new.kind, new.title, coalesce(new.body,''));
  end if;
  return new;
end $$;
revoke all on function private.push_enqueue()
  from public, anon, authenticated;

drop trigger if exists notifications_push on private.notifications;
create trigger notifications_push
  after insert on private.notifications
  for each row execute function private.push_enqueue();

-- Dreno da fila: só service_role (Edge Function). Devolve itens +
-- tokens; push_done marca enviado e apaga tokens mortos (UNREGISTERED).
create or replace function public.push_claim(p_limit int default 50)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare rows jsonb;
begin
  with claimed as (
    select q.id from private.push_queue q
     where q.sent_ms is null and q.attempts < 5
       and q.created_ms > private.now_ms() - 86400000
     order by q.id limit greatest(1, least(coalesce(p_limit,50), 200))
     for update skip locked),
  bumped as (
    update private.push_queue q set attempts = q.attempts + 1
      from claimed c where q.id = c.id
    returning q.id, q.user_id, q.kind, q.title, q.body)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'user_id', b.user_id, 'kind', b.kind,
           'title', b.title, 'body', b.body,
           'tokens', coalesce((select jsonb_agg(t.token)
                                  from private.push_tokens t
                                 where t.user_id = b.user_id), '[]'::jsonb))
         order by b.id), '[]'::jsonb)
    into rows from bumped b;
  return rows;
end $$;

create or replace function public.push_done(
  p_ids bigint[], p_dead_tokens text[] default '{}')
returns jsonb language plpgsql security definer
set search_path = private, public as $$
begin
  update private.push_queue set sent_ms = private.now_ms()
   where id = any(coalesce(p_ids,'{}'::bigint[]));
  delete from private.push_tokens
   where token = any(coalesce(p_dead_tokens,'{}'::text[]));
  delete from private.push_queue
   where sent_ms is not null
     and sent_ms < private.now_ms() - 7*86400000;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.push_claim(int),
  public.push_done(bigint[],text[]) from public, anon, authenticated;
grant execute on function public.push_claim(int),
  public.push_done(bigint[],text[]) to service_role;

-- Agendamento do dreno (pg_cron + pg_net, grátis no Supabase):
-- NÃO roda aqui porque precisa da URL da Edge Function + service_role
-- no Vault. Passo documentado no README da pasta fcm/ (1 minuto no
-- SQL Editor depois de publicar a função). Sem isso, a fila acumula
-- e nenhum push sai — nada quebra no jogo.
