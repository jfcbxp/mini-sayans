-- Império Shinobi — migration 037: corrige criação do primeiro Hokage.
-- A tabela viva private.leaders nasceu de um schema divergente (restauração
-- 2026-12-26): user_id legado é NOT NULL/PK, mas leader_create preenche owner.
-- Opção A: manter user_id, sincronizar user_id<->owner por trigger BEFORE
-- INSERT/UPDATE (preenche a PK antes da checagem) e normalizar a PK para
-- (owner, ordinal), permitindo a linhagem (Primeiro, Segundo...). Colunas
-- legadas fora do schema canônico perdem NOT NULL, exceto colunas de PK.
-- Idempotente; em banco novo (sem user_id) só confere owner/PK.
do $mig$
declare
  c record;
  pk_name text;
  pk_cols text[];
begin
  if exists (select 1 from information_schema.columns
    where table_schema='private' and table_name='leaders'
      and column_name='user_id') then
    execute 'update private.leaders set user_id = owner
              where user_id is null and owner is not null';
    execute 'update private.leaders set owner = user_id
              where owner is null and user_id is not null';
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

  -- Colunas legadas NOT NULL sem default travam inserts canônicos; solta,
  -- mas nunca coluna de PK (user_id incluso: quem preenche é o trigger).
  for c in
    select col.column_name from information_schema.columns col
     where col.table_schema='private' and col.table_name='leaders'
       and col.is_nullable='NO' and col.column_default is null
       and col.column_name not in ('owner','user_id','ordinal','alive',
         'home_v','at_v','name','element','specialty','attrs','relic',
         'level','xp','status','created_ms','appearance')
       and not exists (
         select 1 from pg_index i
           join pg_attribute a on a.attrelid = i.indrelid
             and a.attnum = any(i.indkey)
          where i.indrelid = 'private.leaders'::regclass
            and i.indisprimary and a.attname = col.column_name)
  loop
    execute format('alter table private.leaders alter column %I drop not null',
      c.column_name);
  end loop;

  if not exists (select 1 from private.leaders where owner is null) then
    execute 'alter table private.leaders alter column owner set not null';
  end if;

  -- PK canônica (owner, ordinal). Se a viva é só (user_id), o sucessor do
  -- Hokage morto colidiria; troca preservando user_id via trigger.
  select con.conname,
         array_agg(a.attname order by k.ord)
    into pk_name, pk_cols
    from pg_constraint con
    join unnest(con.conkey) with ordinality as k(attnum, ord) on true
    join pg_attribute a on a.attrelid = con.conrelid and a.attnum = k.attnum
   where con.conrelid = 'private.leaders'::regclass and con.contype = 'p'
   group by con.conname;
  if pk_cols is distinct from array['owner','ordinal'] then
    if pk_name is not null then
      execute format('alter table private.leaders drop constraint %I', pk_name);
    end if;
    execute 'alter table private.leaders
               add constraint leaders_pkey primary key (owner, ordinal)';
  end if;
end $mig$;
