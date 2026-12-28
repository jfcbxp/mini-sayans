-- Império Shinobi — migration 037: corrige criação do primeiro Hokage.
-- A tabela viva private.leaders nasceu de um schema divergente (restauração
-- 2026-12-26) e tem a coluna legada user_id NOT NULL, que leader_create não
-- preenche (preenche owner). Resultado: null value in column "user_id".
-- Correção: sincroniza user_id<->owner, tira NOT NULL de colunas legadas
-- fora do schema canônico e mantém trigger de sincronização. Idempotente;
-- em banco novo (sem user_id) não faz nada além de conferir owner.
do $mig$
declare c record;
begin
  if exists (select 1 from information_schema.columns
    where table_schema='private' and table_name='leaders'
      and column_name='user_id') then
    execute 'update private.leaders set user_id = owner
              where user_id is null and owner is not null';
    execute 'update private.leaders set owner = user_id
              where owner is null and user_id is not null';
    execute 'alter table private.leaders alter column user_id drop not null';
    execute $fn$create or replace function private.leaders_sync_user_id()
      returns trigger language plpgsql as $body$
      begin
        new.owner := coalesce(new.owner, new.user_id);
        new.user_id := coalesce(new.user_id, new.owner);
        return new;
      end $body$$fn$;
    execute 'drop trigger if exists leaders_sync_user_id_trg on private.leaders';
    execute 'create trigger leaders_sync_user_id_trg
      before insert or update on private.leaders
      for each row execute function private.leaders_sync_user_id()';
    execute 'revoke all on function private.leaders_sync_user_id()
      from public, anon, authenticated';
  end if;
  for c in
    select column_name from information_schema.columns
     where table_schema='private' and table_name='leaders'
       and is_nullable='NO' and column_default is null
       and column_name not in ('owner','ordinal','alive','home_v','at_v',
         'name','element','specialty','attrs','relic','level','xp','status',
         'created_ms','appearance')
  loop
    execute format('alter table private.leaders alter column %I drop not null',
      c.column_name);
  end loop;
  if not exists (select 1 from private.leaders where owner is null) then
    execute 'alter table private.leaders alter column owner set not null';
  end if;
end $mig$;
