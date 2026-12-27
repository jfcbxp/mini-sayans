-- Império Shinobi — migração 024: proteção de iniciante + fake limit
-- + ANBU não luta + convite da aldeia selecionada + pop do estacionado
-- Auditoria 2026-12-27 (multiplayer 1, parcial unidades, convite,
-- bug pop_used do ataque estacionado).
--
-- PROTEÇÃO DE INICIANTE: game_config.beginner_days (padrão 3) a partir
-- do cadastro (players.created_at); refundar renova via
-- players.protected_until_ms. Protegido NÃO ataca jogador e NÃO é
-- atacado por jogador (abandonada pode dos dois lados; apoio, mercado
-- e mensagens livres). Espionagem ANBU contra/de protegido também é
-- barrada (é ação hostil; decisão documentada). Exposto em get_state
-- (beginner_protection), map_around (protected/protected_until_ms por
-- aldeia) e player_profile. Jogadores existentes: vale created_at+3d
-- (quem entrou há mais de 3 dias não ganha proteção retroativa).
-- FAKE LIMIT: ataque a JOGADOR exige população das tropas >= 1% da
-- população usada da aldeia atacante (teto, mínimo 1). Contra
-- abandonada não aplica (farm continua livre — decisão documentada).
-- ANBU: marcha de ataque com anbu>0 é recusada (march e
-- march_from_stationed); ANBU é só espião (spy/anbu_post) e defesa.
-- CONVITE: create_invite(p_village default null) nasce perto da
-- aldeia selecionada (null = primeira, compatível com o cliente
-- atual que chama {}); invite_list/invite_revoke p/ listar/revogar
-- (o código não some mais sem rastro).
-- POP_USED: ataque a partir do estacionado conta na aldeia de ORIGEM
-- (meta.home_v), não na hospedeira; marcha spy e posto ANBU contam;
-- Hokage vivo ocupa 10 de população na aldeia-casa (TW paladino=10).
-- Patches guardados/idempotentes, falha fechado nomeando a âncora.

alter table private.game_config
  add column if not exists beginner_days int not null default 3;
alter table private.players
  add column if not exists protected_until_ms bigint;
alter table private.invites
  add column if not exists id bigint generated always as identity,
  add column if not exists from_v bigint;

create or replace function private.protected_until_ms(p_uid uuid)
returns bigint language sql stable security definer
set search_path = private, public as $$
  select case when p_uid is null then null
    else coalesce(
      (select protected_until_ms from private.players where user_id = p_uid),
      (select (extract(epoch from created_at) * 1000)::bigint
              + (select beginner_days from private.game_config where id = 1)
                * 86400000
         from private.players where user_id = p_uid))
    end $$;
create or replace function private.is_protected(p_uid uuid)
returns boolean language sql stable security definer
set search_path = private, public as $$
  select coalesce(private.protected_until_ms(p_uid) > private.now_ms(), false) $$;

-- guarda única de ataque (march + march_from_stationed)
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
create or replace function private.spy_guard(p_uid uuid, p_target_v bigint)
returns void language plpgsql security definer
set search_path = private, public as $$
declare t_owner uuid;
begin
  select owner into t_owner from private.villages where id = p_target_v;
  if t_owner is null or t_owner = p_uid then return; end if;
  if private.is_protected(p_uid) then
    raise exception 'proteção de iniciante: você não espiona jogador até %',
      to_char(to_timestamp(private.protected_until_ms(p_uid)/1000.0)
              at time zone 'America/Belem','DD/MM HH24:MI');
  end if;
  if private.is_protected(t_owner) then
    raise exception 'jogador em proteção de iniciante até % — não pode ser espionado',
      to_char(to_timestamp(private.protected_until_ms(t_owner)/1000.0)
              at time zone 'America/Belem','DD/MM HH24:MI');
  end if;
end $$;
revoke all on function private.protected_until_ms(uuid),
  private.is_protected(uuid),
  private.attack_guard(uuid,bigint,uuid,text,jsonb),
  private.spy_guard(uuid,bigint)
  from public, anon, authenticated;

-- ===== pop_used corrigido (base 019 + home_v/spy/posto/Hokage) =====
create or replace function private.pop_used(p_village bigint, d jsonb)
returns int language plpgsql stable as $$
declare total int := 0; k text; q jsonb; m record;
begin
  for k in select jsonb_object_keys(private.buildings()) loop
    total := total + coalesce((private.buildings()->k->>'pop')::int,0)
      * coalesce((d->'b'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'buildQ','[]'::jsonb)) loop
    if not coalesce((q->>'demolish')::boolean,false) then
      total := total + coalesce((private.buildings()->(q->>'b')->>'pop')::int,0);
    end if;
  end loop;
  for k in select jsonb_object_keys(private.units()) loop
    total := total + coalesce((private.units()->k->>'pop')::int,1)
      * coalesce((d->'troops'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'trainQ','[]'::jsonb)) loop
    total := total + coalesce((private.units()->(q->>'unit')->>'pop')::int,1)
      * coalesce((q->>'left')::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'woundedQ','[]'::jsonb)) loop
    total := total + coalesce((private.units()->(q->>'unit')->>'pop')::int,1)
      * coalesce((q->>'left')::int,0);
  end loop;
  -- marchas: ida conta na ORIGEM (meta.home_v no ataque estacionado,
  -- senão from_v — nunca na hospedeira); volta/feridos contam no destino
  for m in select troops from private.marches
            where not done and owner is not null
              and not coalesce((meta->>'trade')::boolean,false)
              and ((kind in ('attack','support','spy')
                    and coalesce(case when (meta->>'home_v') ~ '^[0-9]+$'
                                      then (meta->>'home_v')::bigint end,
                                 from_v) = p_village)
                or (to_v = p_village and kind in ('return','wounded'))) loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  for m in select troops from private.stationed_troops
            where from_v = p_village loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  -- ANBU posicionado continua sendo seu ninja (pop 2)
  total := total + 2 * (select count(*)::int from private.anbu_posts
                         where from_v = p_village and active);
  -- Hokage vivo: 10 de população na aldeia-casa
  total := total + 10 * (select count(*)::int from private.leaders
                          where home_v = p_village and alive);
  return total;
end $$;
revoke all on function private.pop_used(bigint,jsonb)
  from public, anon, authenticated;

-- ===== convite da aldeia selecionada + listar/revogar =====
drop function if exists public.create_invite();
create or replace function public.create_invite(p_village bigint default null)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; f record; code text;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if p_village is not null then
    select * into v from private.villages
     where id = p_village and owner = uid;
    if not found then raise exception 'aldeia inválida'; end if;
  else
    select * into v from private.villages where owner = uid order by id limit 1;
    if not found then raise exception 'sem aldeia'; end if;
  end if;
  select * into f from private.free_field_near(v.x, v.y);
  if not found then raise exception 'sem campo livre perto'; end if;
  code := substr(md5(random()::text || private.now_ms()::text || uid::text), 1, 12);
  insert into private.invites(code_hash, from_user, from_v, x, y, expires_at)
    values (private.hash_code(code), uid, v.id, f.x, f.y,
            now() + interval '48 hours');
  return jsonb_build_object('code', code,
    'spawn', jsonb_build_object('x',f.x,'y',f.y),
    'from_village', v.id, 'from_x', v.x, 'from_y', v.y,
    'expires_at', now() + interval '48 hours');
end $$;
create or replace function public.invite_list() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  return jsonb_build_object('invites', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', i.id, 'x', i.x, 'y', i.y, 'from_v', i.from_v,
      'expires_at', i.expires_at,
      'used', i.used_by is not null,
      'used_by_name', (select name from private.players
                        where user_id = i.used_by),
      'expired', i.expires_at <= now()) order by i.expires_at desc)
      from private.invites i where i.from_user = uid), '[]'::jsonb));
end $$;
create or replace function public.invite_revoke(p_id bigint) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  delete from private.invites
   where id = p_id and from_user = uid and used_by is null;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'convite inválido ou já usado'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.create_invite(bigint),
  public.invite_list(), public.invite_revoke(bigint) from public, anon;
grant execute on function public.create_invite(bigint),
  public.invite_list(), public.invite_revoke(bigint) to authenticated;

-- ===== patches: march / march_from_stationed / spy / refound =====
do $$
declare def text; a text;
begin
  -- march
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'march';
  if def is null then raise exception '024 anchor march: public.march não existe'; end if;
  if position('attack_guard' in def) = 0 then
    a := 'if p_kind = ''attack'' and target_owner = uid then raise exception ''não ataque a si mesmo''; end if;';
    if position(a in def) = 0 then
      raise exception '024 anchor march-guard: %', a;
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10) || '  perform private.attack_guard(uid, v.id, target_owner, p_kind, p_troops); -- 024'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '024: march com attack_guard';
  else raise notice '024: march já tem attack_guard'; end if;

  -- march_from_stationed (população é da origem st.from_v)
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'march_from_stationed';
  if def is null then
    raise exception '024 anchor march-stationed: public.march_from_stationed não existe';
  end if;
  if position('attack_guard' in def) = 0 then
    a := 'if target_owner = uid then raise exception ''não ataque a si mesmo''; end if;';
    if position(a in def) = 0 then
      raise exception '024 anchor march-stationed-guard: %', a;
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10) || '  perform private.attack_guard(uid, st.from_v, target_owner, ''attack'', p_troops); -- 024'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '024: march_from_stationed com attack_guard';
  else raise notice '024: march_from_stationed já tem attack_guard'; end if;

  -- spy
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'spy';
  if def is null then raise exception '024 anchor spy: public.spy não existe'; end if;
  if position('spy_guard' in def) = 0 then
    a := 'if target_id = v.id then raise exception ''destino é a própria aldeia''; end if;';
    if position(a in def) = 0 then
      raise exception '024 anchor spy-guard: %', a;
    end if;
    def := substring(def from 1 for position(a in def) + length(a) - 1)
      || chr(10) || '  perform private.spy_guard(uid, target_id); -- 024'
      || substring(def from position(a in def) + length(a));
    execute def;
    raise notice '024: spy com spy_guard';
  else raise notice '024: spy já tem spy_guard'; end if;

  -- refound renova a proteção
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'refound_village';
  if def is null then
    raise exception '024 anchor refound: public.refound_village não existe';
  end if;
  if position('protected_until_ms' in def) = 0 then
    a := 'insert into private.audit_log(account, at_ms, action, detail)';
    if position(a in def) = 0 then
      raise exception '024 anchor refound-protection: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || 'update private.players set protected_until_ms = private.now_ms()'
      || ' + (select beginner_days from private.game_config where id = 1)'
      || ' * 86400000 where user_id = uid; -- 024'
      || chr(10) || '  '
      || substring(def from position(a in def));
    execute def;
    raise notice '024: refound renova proteção';
  else raise notice '024: refound já renova proteção'; end if;
end $$;

-- ===== exposição: get_state / map_around / player_profile =====
do $$
declare def text; a text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_state';
  if def is null then raise exception '024 anchor get_state: não existe'; end if;
  if position('beginner_protection' in def) = 0 then
    a := '''population'',';
    if position(a in def) = 0 then
      raise exception '024 anchor get_state-population: %', a;
    end if;
    def := substring(def from 1 for position(a in def) - 1)
      || '''beginner_protection'', jsonb_build_object('
      || '''until_ms'', private.protected_until_ms(uid), '
      || '''active'', private.is_protected(uid)), '
      || substring(def from position(a in def));
    execute def;
    raise notice '024: get_state expõe beginner_protection';
  else raise notice '024: get_state já expõe beginner_protection'; end if;

  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'map_around';
  if def is null then raise exception '024 anchor map: não existe'; end if;
  if position('protected_until_ms' in def) = 0 then
    a := 'private.village_element(v.data, v.x, v.y) as element,';
    if position(a in def) = 0 then
      raise exception '024 anchor map-element: %', a;
    end if;
    def := replace(def, a, a
      || ' private.protected_until_ms(v.owner) as protected_until_ms,'
      || ' private.is_protected(v.owner) as protected,');
    a := '''stationed_support_genin'', 0));';
    if position(a in def) > 0 then
      def := replace(def, a,
        '''protected'', false, ''protected_until_ms'', null, '
        || '''stationed_support_genin'', 0));');
    end if;
    execute def;
    raise notice '024: map_around expõe protected';
  else raise notice '024: map_around já expõe protected'; end if;

  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'player_profile';
  if def is not null and position('protected_until_ms' in def) = 0 then
    a := '''od_atk'', target.od_atk,';
    if position(a in def) = 0 then
      raise exception '024 anchor profile-od: %', a;
    end if;
    def := replace(def, a,
      '''protected'', private.is_protected(target.user_id), '
      || '''protected_until_ms'', private.protected_until_ms(target.user_id), '
      || a);
    execute def;
    raise notice '024: player_profile expõe protected';
  end if;
end $$;
