-- Império Shinobi — migração 033: duelo de Hokages (última mecânica)
-- João 2026-12-27: clicar aldeia/perfil de jogador -> desafiar Hokage
-- amigável ou mortal, ambos online, arena tempo real (Supabase
-- Realtime broadcast, canal duel-<id>, host simula).
-- Amigável: nada. Mortal (os dois confirmam ao aceitar): vencedor
-- +1 nível teto 10; perdedor leader_resolve_fall razão 1 (10% morre,
-- 90% ferido grave 12h, Hospital acelera — regra 032).
-- Resultado: os dois reportam; acordo aplica; divergência ou um só
-- reportando por >10min = anulado sem consequência (anti-abuso v1).
-- Online = last_seen_ms últimos 10 min. Hokage vivo e em casa.
-- Idempotente. Backup antes (pai). Cliente degrada sem ela.

create table if not exists private.duels(
  id uuid primary key default gen_random_uuid(),
  challenger uuid not null, target uuid not null,
  mode text not null check (mode in ('friendly','mortal')),
  status text not null default 'pending'
    check (status in ('pending','accepted','declined','expired','done','void')),
  winner uuid, challenger_report boolean, target_report boolean,
  created_ms bigint not null, expires_ms bigint not null,
  accepted_ms bigint, resolved_ms bigint);
create index if not exists duels_target_idx on private.duels(target,status);
create index if not exists duels_challenger_idx on private.duels(challenger,status);
revoke all on private.duels from public, anon, authenticated;

alter table private.leaders add column if not exists appearance jsonb not null
  default '{"preset":"preset1"}'::jsonb;
create or replace function private.leader_appearance_norm(p jsonb)
returns jsonb language sql immutable as $$
  -- SOMENTE 8 presets pré-gerados (João 2026-12-27: tint livre de
  -- cabelo/roupa sempre vazava; todos de manto de Hokage).
  -- Legado {hair,hair_color,outfit,outfit_color} -> preset próximo.
  select jsonb_build_object('preset',
    case
      when p->>'preset' in ('preset1','preset2','preset3','preset4',
                             'preset5','preset6','preset7','preset8')
        then p->>'preset'
      when p->>'hair' = 'longo' then 'preset8'
      when p->>'hair' = 'tigela' then 'preset6'
      when p->>'hair' = 'rabo' then 'preset7'
      when p->>'hair_color' = 'loiro' then 'preset2'
      when p->>'hair_color' = 'rosa' then 'preset3'
      when p->>'hair_color' in ('branco','prata','roxo') then 'preset4'
      when p->>'hair_color' = 'vermelho' then 'preset5'
      when p->>'hair_color' = 'verde' then 'preset6'
      else 'preset1' end) $$;
create or replace function private.duel_leader_json(p_uid uuid) returns jsonb
language sql stable security definer set search_path = private, public as $$
  select jsonb_build_object('name',l.name,'level',l.level,'element',l.element,'specialty',l.specialty,
    'title',private.leader_title(l.ordinal),
    'appearance',private.leader_appearance_norm(coalesce(l.appearance,'{}'::jsonb)))
    from private.leaders l where l.owner = p_uid and l.alive
    order by l.ordinal desc limit 1 $$;

create or replace function private.duel_ready(p_uid uuid) returns boolean
language sql stable security definer set search_path = private, public as $$
  select exists(select 1 from private.players
                 where user_id = p_uid
                   and coalesce(last_seen_ms,0) > private.now_ms() - 600000)
     and exists(select 1 from private.leaders
                 where owner = p_uid and alive and status = 'home') $$;

create or replace function public.duel_create(p_name text, p_mode text)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); tgt uuid; me text; d record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  if p_mode not in ('friendly','mortal') then raise exception 'modo inválido'; end if;
  select user_id into tgt from private.players
   where lower(name) = lower(btrim(coalesce(p_name,'')));
  if tgt is null then raise exception 'jogador não encontrado'; end if;
  if tgt = uid then raise exception 'você não pode desafiar a si mesmo'; end if;
  if not private.duel_ready(uid) then
    raise exception 'seu Hokage precisa estar vivo e em casa para duelar'; end if;
  if not private.duel_ready(tgt) then
    raise exception 'o oponente precisa estar online com o Hokage em casa'; end if;
  update private.duels set status = 'expired'
   where status = 'pending' and expires_ms < private.now_ms();
  if exists(select 1 from private.duels where status in ('pending','accepted')
             and (challenger in (uid,tgt) or target in (uid,tgt))) then
    raise exception 'já existe um duelo pendente envolvendo um de vocês'; end if;
  insert into private.duels(challenger,target,mode,created_ms,expires_ms)
  values(uid,tgt,p_mode,private.now_ms(),private.now_ms()+120000)
  returning * into d;
  select name into me from private.players where user_id = uid;
  perform private.notify(tgt,'duel_challenge','⚔️ Desafio de Hokage',
    me || ' desafiou seu Hokage para um duelo '
    || case when p_mode='mortal' then 'MORTAL (vencedor +1 nível; perdedor ferido grave ou morre)'
            else 'amigável' end || '. Aceite em até 2 minutos.');
  return jsonb_build_object('duel_id',d.id,'mode',d.mode,'expires_ms',d.expires_ms,
    'target_leader',private.duel_leader_json(tgt));
end $$;

create or replace function public.duel_respond(p_duel uuid, p_accept boolean)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); d record;
begin
  select * into d from private.duels where id = p_duel for update;
  if not found or d.target <> uid or d.status <> 'pending' then
    raise exception 'desafio não encontrado ou já respondido'; end if;
  if d.expires_ms < private.now_ms() then
    update private.duels set status='expired' where id = p_duel;
    raise exception 'desafio expirado'; end if;
  if p_accept and not private.duel_ready(uid) then
    raise exception 'seu Hokage precisa estar vivo e em casa'; end if;
  update private.duels set status = case when p_accept then 'accepted' else 'declined' end,
    accepted_ms = case when p_accept then private.now_ms() end
   where id = p_duel;
  return jsonb_build_object('ok',true,'accepted',p_accept,'mode',d.mode,
    'opp_leader',private.duel_leader_json(d.challenger));
end $$;

create or replace function public.duel_pending() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); inv record; acc record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  update private.duels set status='expired'
   where status='pending' and expires_ms < private.now_ms();
  select d.id,d.mode,p.name as from_name,
         (select jsonb_build_object('name',l.name,'level',l.level,
                  'element',l.element,'title',private.leader_title(l.ordinal))
            from private.leaders l where l.owner=d.challenger and l.alive
            order by l.ordinal desc limit 1) as leader into inv
    from private.duels d join private.players p on p.user_id = d.challenger
   where d.target = uid and d.status = 'pending' order by d.created_ms desc limit 1;
  select d.id,d.mode into acc from private.duels d
   where d.challenger = uid and d.status = 'accepted'
     and d.accepted_ms > private.now_ms() - 300000
   order by d.accepted_ms desc limit 1;
  return jsonb_build_object(
    'invite', case when inv.id is null then null else
      jsonb_build_object('id',inv.id,'mode',inv.mode,'from',inv.from_name,'leader',inv.leader) end,
    'accepted', case when acc.id is null then null else
      jsonb_build_object('id',acc.id,'mode',acc.mode) end);
end $$;

create or replace function public.duel_report(p_duel uuid, p_won boolean)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); d record; win uuid; lose uuid; l record;
begin
  select * into d from private.duels where id = p_duel for update;
  if not found or uid not in (d.challenger,d.target) or d.status <> 'accepted' then
    raise exception 'duelo não encontrado ou já resolvido'; end if;
  if uid = d.challenger then
    update private.duels set challenger_report = p_won where id = p_duel;
  else
    update private.duels set target_report = p_won where id = p_duel;
  end if;
  select * into d from private.duels where id = p_duel;
  if d.challenger_report is null or d.target_report is null then
    if d.accepted_ms < private.now_ms() - 600000 then
      update private.duels set status='void',resolved_ms=private.now_ms() where id=p_duel;
      return jsonb_build_object('resolved',true,'void',true);
    end if;
    return jsonb_build_object('resolved',false,'waiting',true);
  end if;
  if d.challenger_report = d.target_report then
    update private.duels set status='void',resolved_ms=private.now_ms() where id=p_duel;
    return jsonb_build_object('resolved',true,'void',true,
      'reason','relatos divergentes');
  end if;
  win := case when d.challenger_report then d.challenger else d.target end;
  lose := case when win = d.challenger then d.target else d.challenger end;
  update private.duels set status='done',winner=win,resolved_ms=private.now_ms()
   where id = p_duel;
  if d.mode = 'mortal' then
    update private.leaders set level = least(10, level + 1)
     where owner = win and alive;
    select * into l from private.leaders where owner = lose and alive
     order by ordinal desc limit 1;
    if found then
      perform private.leader_resolve_fall(lose, l.ordinal, 100, 100,
        'caiu em duelo mortal de Hokages');
    end if;
    perform private.notify(win,'duel_challenge','🏆 Duelo mortal vencido',
      'Seu Hokage venceu o duelo mortal e subiu +1 nível (máximo 10).');
    perform private.notify(lose,'duel_challenge','💀 Duelo mortal perdido',
      'Seu Hokage caiu no duelo mortal: ferido grave ou morte (10%).');
  end if;
  return jsonb_build_object('resolved',true,'winner_is_you',win = uid,'mode',d.mode);
end $$;

revoke all on function private.duel_ready(uuid) from public, anon, authenticated;
grant execute on function public.duel_create(text,text),
  public.duel_respond(uuid,boolean), public.duel_pending(),
  public.duel_report(uuid,boolean) to authenticated;
revoke all on function public.duel_create(text,text),
  public.duel_respond(uuid,boolean), public.duel_pending(),
  public.duel_report(uuid,boolean) from public, anon;

-- Push do desafio (fila 030): kind duel_challenge acorda o celular.
create or replace function private.push_enqueue()
returns trigger language plpgsql security definer
set search_path = private, public as $$
begin
  if new.kind in ('attack_incoming','message','report','battle_win',
                  'battle_loss','conquest','clan_invite','support',
                  'duel_challenge')
     and exists (select 1 from private.push_tokens
                  where user_id = new.account) then
    insert into private.push_queue(user_id, kind, title, body)
    values (new.account, new.kind, new.title, coalesce(new.body,''));
  end if;
  return new;
end $$;
revoke all on function private.push_enqueue() from public, anon, authenticated;

alter table private.leaders add column if not exists eye text
  check (eye in ('sharingan','byakugan'));

-- ===== aparência do Hokage (João, mesma data) =====
-- Monumento define roupa, cabelo e cor do cabelo; vale no motor de
-- batalha e no duelo; rival vê no modal/arena.
-- appearance {preset: preset1..preset8} validado aqui (só presets).
alter table private.leaders
  add column if not exists appearance jsonb not null
  default '{"preset":"preset1"}'::jsonb;

create or replace function private.leader_appearance_norm(p jsonb)
returns jsonb language sql immutable as $$
  -- SOMENTE 8 presets pré-gerados (João 2026-12-27: tint livre de
  -- cabelo/roupa sempre vazava; todos de manto de Hokage).
  -- Legado {hair,hair_color,outfit,outfit_color} -> preset próximo.
  select jsonb_build_object('preset',
    case
      when p->>'preset' in ('preset1','preset2','preset3','preset4',
                             'preset5','preset6','preset7','preset8')
        then p->>'preset'
      when p->>'hair' = 'longo' then 'preset8'
      when p->>'hair' = 'tigela' then 'preset6'
      when p->>'hair' = 'rabo' then 'preset7'
      when p->>'hair_color' = 'loiro' then 'preset2'
      when p->>'hair_color' = 'rosa' then 'preset3'
      when p->>'hair_color' in ('branco','prata','roxo') then 'preset4'
      when p->>'hair_color' = 'vermelho' then 'preset5'
      when p->>'hair_color' = 'verde' then 'preset6'
      else 'preset1' end) $$;
revoke all on function private.leader_appearance_norm(jsonb)
  from public, anon, authenticated;

-- leader_json expõe appearance (base 032 + campo novo)
create or replace function private.leader_json(l private.leaders) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'ordinal', l.ordinal, 'title', private.leader_title(l.ordinal),
    'name', l.name, 'element', l.element, 'specialty', l.specialty,
    'attrs', l.attrs, 'relic', l.relic, 'level', l.level, 'xp', l.xp,
    'xp_next', null, 'level_max', 10,
    'next_level_on_return', l.level < 10,
    'points_budget', 3 * l.level,
    'points_used', coalesce((select sum(value::int)
                               from jsonb_each_text(l.attrs)), 0),
    'status', l.status, 'alive', l.alive,
    'home_v', l.home_v, 'at_v', l.at_v,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'wounded_until', l.wounded_until,
    'appearance', private.leader_appearance_norm(l.appearance), 'eye', l.eye,
    'power_attack', private.leader_power(l, 'attack'),
    'power_defense', private.leader_power(l, 'defense'),
    'pending', l.pending, 'died_ms', l.died_ms, 'cause', l.cause,
    'created_ms', l.created_ms) $$;
revoke all on function private.leader_json(private.leaders)
  from public, anon, authenticated;

-- leader_tick aplica appearance pendente (sintonização) + ferido (032)
create or replace function private.leader_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare l record;
begin
  update private.leaders set
    name = pending->>'name', element = pending->>'element',
    specialty = pending->>'specialty', attrs = pending->'attrs',
    relic = pending->>'relic',
    appearance = private.leader_appearance_norm(
      coalesce(pending->'appearance', appearance)),
    pending = null, attune_until = null, status = 'home'
  where alive and status = 'attuning' and pending is not null
    and attune_until <= private.now_ms();
  for l in select * from private.leaders
            where alive and status = 'wounded'
              and coalesce(wounded_until,0) <= private.now_ms()
            for update loop
    update private.leaders set status = 'home', at_v = home_v,
      wounded_until = null
     where owner = l.owner and ordinal = l.ordinal;
    perform private.notify(l.owner, 'leader',
      '👑 ' || l.name || ' se recuperou',
      l.name || ' (' || private.leader_title(l.ordinal)
      || ') terminou a recuperação e está de volta, pronto para marchar.');
  end loop;
end $$;
revoke all on function private.leader_tick()
  from public, anon, authenticated;

-- create/configure ganham p_appearance (default null = padrão/atual).
-- Aparência sozinha NÃO sintoniza: troca imediata em casa.
drop function if exists public.leader_create(bigint,text,text,text,jsonb,text);
create or replace function public.leader_create(
  p_village bigint, p_name text, p_element text, p_specialty text,
  p_attrs jsonb, p_relic text, p_appearance jsonb default null)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; ord int; l private.leaders%rowtype;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events(); perform private.leader_tick();
  if char_length(btrim(coalesce(p_name,''))) not between 2 and 24 then
    raise exception 'nome do HOKAGE deve ter 2 a 24 caracteres'; end if;
  if p_element not in ('fogo','agua','terra','raio','vento') then
    raise exception 'elemento inválido'; end if;
  if p_specialty not in ('ninjutsu','taijutsu','genjutsu','barreira','invocacao') then
    raise exception 'especialidade inválida'; end if;
  if p_relic not in ('manto_brasa','lamina_vendaval','punhos_pedra','selo_muralha',
      'tambor_investida','olho_campo','cetro_emissario','martelo_cerco') then
    raise exception 'relíquia inválida'; end if;
  if not private.leader_attrs_ok(p_attrs, 3) then
    raise exception 'atributos inválidos: soma máxima 3 no nível 1, cada um 0 a 12'; end if;
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  if coalesce((v.data->'b'->>'monument')::int,0) < 1 then
    raise exception 'requer Torre do Hokage nível 1 nesta aldeia'; end if;
  if exists (select 1 from private.leaders where owner = uid and alive) then
    raise exception 'já existe um HOKAGE vivo'; end if;
  if (v.data->'res'->>0)::numeric < 500 or (v.data->'res'->>1)::numeric < 500
     or (v.data->'res'->>2)::numeric < 500 then
    raise exception 'recursos insuficientes: o ritual custa 500/500/500'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric - 500, (v.data->'res'->>1)::numeric - 500,
    (v.data->'res'->>2)::numeric - 500]));
  update private.villages set data = v.data where id = v.id;
  select coalesce(max(ordinal),0) + 1 into ord from private.leaders where owner = uid;
  insert into private.leaders(owner, ordinal, alive, home_v, at_v, name,
      element, specialty, attrs, relic, level, xp, status, appearance, eye)
    values (uid, ord, true, v.id, v.id, btrim(p_name), p_element, p_specialty,
      private.leader_attrs_norm(p_attrs), p_relic, 1, 0, 'home',
      private.leader_appearance_norm(p_appearance),
      case coalesce(v.data->>'doujutsu', private.doujutsu_kind(v.x, v.y))
        when 'sha' then 'sharingan' when 'bya' then 'byakugan' end)
    returning * into l;
  return jsonb_build_object('ok', true, 'leader', private.leader_json(l));
end $$;

drop function if exists public.leader_configure(bigint,text,text,text,jsonb,text);
create or replace function public.leader_configure(
  p_village bigint, p_name text, p_element text, p_specialty text,
  p_attrs jsonb, p_relic text, p_appearance jsonb default null)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; l private.leaders%rowtype;
  identity_change boolean; now bigint := private.now_ms();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events(); perform private.leader_tick();
  if char_length(btrim(coalesce(p_name,''))) not between 2 and 24 then
    raise exception 'nome do HOKAGE deve ter 2 a 24 caracteres'; end if;
  if p_element not in ('fogo','agua','terra','raio','vento') then
    raise exception 'elemento inválido'; end if;
  if p_specialty not in ('ninjutsu','taijutsu','genjutsu','barreira','invocacao') then
    raise exception 'especialidade inválida'; end if;
  if p_relic not in ('manto_brasa','lamina_vendaval','punhos_pedra','selo_muralha',
      'tambor_investida','olho_campo','cetro_emissario','martelo_cerco') then
    raise exception 'relíquia inválida'; end if;
  select * into l from private.leaders where owner = uid and alive for update;
  if not found then raise exception 'nenhum HOKAGE vivo'; end if;
  if l.status <> 'home' or l.at_v is distinct from p_village then
    raise exception 'HOKAGE precisa estar em casa nesta aldeia para configurar'; end if;
  select * into v from private.villages where id = p_village and owner = uid;
  if not found then raise exception 'aldeia inválida'; end if;
  if not private.leader_attrs_ok(p_attrs, 3 * l.level) then
    raise exception 'atributos inválidos: soma máxima %, cada um 0 a 12', 3 * l.level; end if;
  identity_change := p_element <> l.element or p_specialty <> l.specialty
                     or p_relic <> l.relic;
  if not identity_change then
    update private.leaders set name = btrim(p_name),
      attrs = private.leader_attrs_norm(p_attrs),
      appearance = private.leader_appearance_norm(coalesce(p_appearance, appearance))
     where owner = uid and ordinal = l.ordinal returning * into l;
    return jsonb_build_object('ok', true, 'attuning', false,
      'leader', private.leader_json(l));
  end if;
  v.data := private.tick_data(v.data);
  if coalesce((v.data->'b'->>'monument')::int,0) < 1 then
    raise exception 'sintonização requer Torre do Hokage nível 1 nesta aldeia'; end if;
  if coalesce(l.cooldown_until,0) > now then
    raise exception 'sintonização em cooldown até %', l.cooldown_until; end if;
  update private.leaders set status = 'attuning',
    attune_until = now + 2 * 3600 * 1000,
    cooldown_until = now + 24 * 3600 * 1000,
    pending = jsonb_build_object('name', btrim(p_name), 'element', p_element,
      'specialty', p_specialty, 'attrs', private.leader_attrs_norm(p_attrs),
      'relic', p_relic,
      'appearance', private.leader_appearance_norm(coalesce(p_appearance, appearance)))
   where owner = uid and ordinal = l.ordinal returning * into l;
  return jsonb_build_object('ok', true, 'attuning', true,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'leader', private.leader_json(l));
end $$;
revoke all on function public.leader_create(bigint,text,text,text,jsonb,text,jsonb),
  public.leader_configure(bigint,text,text,text,jsonb,text,jsonb)
  from public, anon;
grant execute on function public.leader_create(bigint,text,text,text,jsonb,text,jsonb),
  public.leader_configure(bigint,text,text,text,jsonb,text,jsonb)
  to authenticated;

-- duelo: rival vê aparência no modal e na arena
create or replace function private.duel_leader_json(p_uid uuid) returns jsonb
language sql stable security definer set search_path = private, public as $$
  select jsonb_build_object('name',l.name,'level',l.level,'element',l.element,'specialty',l.specialty,
    'title',private.leader_title(l.ordinal),
    'appearance',private.leader_appearance_norm(l.appearance),'eye',l.eye)
    from private.leaders l where l.owner = p_uid and l.alive
    order by l.ordinal desc limit 1 $$;
revoke all on function private.duel_leader_json(uuid)
  from public, anon, authenticated;

create or replace function public.duel_pending() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); inv record; acc record;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  update private.duels set status='expired'
   where status='pending' and expires_ms < private.now_ms();
  select d.id,d.mode,p.name as from_name,
         private.duel_leader_json(d.challenger) as leader into inv
    from private.duels d join private.players p on p.user_id = d.challenger
   where d.target = uid and d.status = 'pending' order by d.created_ms desc limit 1;
  select d.id,d.mode,private.duel_leader_json(d.target) as opp_leader into acc
    from private.duels d
   where d.challenger = uid and d.status = 'accepted'
     and d.accepted_ms > private.now_ms() - 300000
   order by d.accepted_ms desc limit 1;
  return jsonb_build_object(
    'invite', case when inv.id is null then null else
      jsonb_build_object('id',inv.id,'mode',inv.mode,'from',inv.from_name,'leader',inv.leader) end,
    'accepted', case when acc.id is null then null else
      jsonb_build_object('id',acc.id,'mode',acc.mode,'opp_leader',acc.opp_leader) end);
end $$;

-- battle json: appearance dos dois Hokages p/ o motor de batalha
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null or position('atk_leader.appearance' in def) > 0 then return; end if;
  def := replace(def, $x$'fell', atk_leader_fell,$x$,
    $x$'fell', atk_leader_fell, 'appearance', private.leader_appearance_norm(atk_leader.appearance),$x$);
  def := replace(def, $x$'fell', def_leader_fell,$x$,
    $x$'fell', def_leader_fell, 'appearance', private.leader_appearance_norm(def_leader.appearance),$x$);
  if position('atk_leader.appearance' in def) > 0 then execute def; end if;
end $$;

-- ===== Doujutsu do Hokage (João 2026-12-27) =====
-- Só herda olho se CRIADO no Monumento de aldeia especial que o
-- jogador controla (olho vermelho=sharingan, branco=byakugan).
-- Sem olho = sem botão na arena. Sharingan: 5s cenário vermelho,
-- rival/projéteis lentos, ele normal, recarga 60s. Byakugan: dano
-- dobrado 5s, recarga 60s. (Efeitos no cliente do duelo.)
