-- Império Shinobi — migração 048: push de mensagem e de feixe do Hokage
-- João 2026-12-29: "quando eu mandar uma msg ou mandar o feixe deve
-- chegar um push no meu amigo".
-- Auditoria: mensagem já gerava push (msg_send -> notify kind 'message',
-- que está na lista do push_enqueue desde a 030). O feixe NÃO: o
-- hokage_support_start notifica o aliado com kind 'leader', que não
-- está na lista — sino tocava, celular não acordava.
-- Correção: kind próprio 'hokage_support' na notificação do feixe e
-- na lista do push_enqueue. 'leader' continua sem push (nível, ferido,
-- recuperação não acordam o celular). Idempotente.
-- Backup antes de aplicar, como sempre. SQL também em imperio-shinobi/sql/.

-- fila de push: lista completa (030 + duel_challenge da 033 + feixe)
create or replace function private.push_enqueue()
returns trigger language plpgsql security definer
set search_path = private, public as $$
begin
  if new.kind in ('attack_incoming','message','report','battle_win',
                  'battle_loss','conquest','clan_invite','support',
                  'duel_challenge','hokage_support')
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

-- feixe: notificação ao aliado nasce com kind que acorda o celular
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'hokage_support_start';
  if def is null then
    raise exception '048: hokage_support_start não existe — nada aplicado';
  end if;
  if position('hokage_support''' in def) > 0
     and position('Domo do Hokage a caminho' in def) > 0 then
    raise notice '048: feixe já notifica com hokage_support';
    return;
  end if;
  def := replace(def,
    'perform private.notify(target_owner, ''leader'',',
    'perform private.notify(target_owner, ''hokage_support'',');
  if position('notify(target_owner, ''hokage_support''' in def) = 0 then
    raise exception '048 anchor notify do feixe — nada aplicado';
  end if;
  execute def;
end $$;
