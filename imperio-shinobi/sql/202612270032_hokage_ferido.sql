-- Império Shinobi — migração 032: Hokage ferido grave (90/10) + força
-- João 2026-12-27: "só 10% de chance de morrer em batalha. Ou se a
-- desvantagem for muito grande. Exemplo mandar só o Hokage contra 100
-- ninjas. Hokages bem evoluídos pode facilmente dar conta de 10 ninjas
-- ou mais".
--
-- REGRA NOVA (quando o Hokage CAI em batalha — a chance de cair continua
-- a mesma: até 60% conforme a perda do lado, velocidade/olho_campo
-- reduzem):
--   razão = força bruta inimiga / força bruta do lado dele
--     razão <= 2  -> 10% morre, 90% FERIDO GRAVE
--     razão 2..4  -> morte sobe linear de 10% a 50%
--     razão 4..6  -> morte sobe linear de 50% a 100%
--     razão >= 6  -> morte CERTA (ex.: Hokage nível 1 sozinho contra
--                    100 Genin: razão ~6,6)
--   Força bruta atacante = soma das 3 frentes de ataque (com Hokage);
--   defensor = soma das 3 frentes de defesa bruta (tropas+base+muralha
--   no d_raw, com Hokage). Sorte/moral/noite NÃO entram na razão.
-- FERIDO GRAVE: status 'wounded', fora de combate/marcha/configuração,
-- levado p/ a aldeia de origem, recuperação 12h reduzida pelo Hospital
-- da aldeia de origem (+25% velocidade/nível, igual aos feridos comuns;
-- Hospital 20 = 2h). Ao vencer o prazo, leader_tick devolve p/ 'home'
-- e notifica. Não ocupa vaga de ferido comum nem morre por capacidade.
-- MORTE: continua permanente (linhagem, sucessor nível 1 ordinal seguinte).
-- Relatório/notificação dizem o desfecho; battle.leader.* ganha
-- outcome ('survived'|'wounded'|'dead'), death_chance e wounded_until.
--
-- FORÇA revisada (leader_power): nível e atributos pesam mais.
--   Ataque: 140 + 80/nível acima do 1 + 30/força + 18/chakra + esp/rel
--   Defesa: 120 + 70/nível acima do 1 + 24/estratégia + 18/chakra + idem
--   (antes 120+60/25/15 e 100+50/20/15). Hokage nível 10 bem montado:
--   poder pessoal ~1.550; sozinho vence 10 Genin com folga e encara
--   dezenas. Nível 1 sozinho também vence poucos Genin, mas 100 Genin
--   é desvantagem extrema = morte certa se cair (e cai: perda total).
-- EVOLUÇÃO (João, mesma data): cada RETORNO bem-sucedido de batalha
-- (Hokage atacante que sobreviveu sem cair e chega em casa na marcha
-- de retorno) dá +1 nível, teto nível 10. Sem XP: leader_grant_xp vira
-- no-op, xp_next some do JSON. Recall de apoio, retorno de conquista/
-- estacionado e defesa em casa NÃO sobem nível (só retorno de batalha).
-- Ferido grave não retorna marchando: não sobe. Atributos: 3×nível
-- (nível 10 = 30 pontos). Força acima já escala até o 10.
-- Idempotente. Backup antes (pai). Cliente degrada sem ela.

alter table private.leaders
  add column if not exists wounded_until bigint;
update private.leaders set level = 10 where level > 10;
do $$
begin
  alter table private.leaders drop constraint if exists leaders_level_check;
  alter table private.leaders add constraint leaders_level_check
    check (level between 1 and 10);
exception when duplicate_object then null;
end $$;
-- sem XP: batalha não sobe nível; só o retorno bem-sucedido (+1, teto 10)
create or replace function private.leader_grant_xp(
  p_owner uuid, p_ordinal int, p_gain int) returns int
language sql security definer set search_path = private, public as $$
  select coalesce((select least(10, level) from private.leaders
                    where owner = p_owner and ordinal = p_ordinal), 1) $$;
revoke all on function private.leader_grant_xp(uuid,int,int)
  from public, anon, authenticated;
do $$
begin
  alter table private.leaders drop constraint if exists leaders_status_check;
  alter table private.leaders add constraint leaders_status_check
    check (status in ('home','marching','supporting','attuning','wounded','dead'));
exception when duplicate_object then null;
end $$;

-- ===== força pessoal revisada =====
create or replace function private.leader_power(l private.leaders, p_side text)
returns numeric language plpgsql immutable as $$
begin
  if p_side = 'attack' then
    return 140 + 80 * (l.level - 1)
      + 30 * least(12, coalesce((l.attrs->>'forca')::int,0))
      + 18 * least(12, coalesce((l.attrs->>'chakra')::int,0))
      + case l.specialty when 'taijutsu' then 60 when 'ninjutsu' then 40
          when 'invocacao' then 40 when 'genjutsu' then 20 else 0 end
      + case l.relic when 'punhos_pedra' then 50 when 'lamina_vendaval' then 40
          when 'martelo_cerco' then 40 when 'manto_brasa' then 30
          when 'tambor_investida' then 20 when 'olho_campo' then 10
          when 'cetro_emissario' then 10 else 0 end;
  else
    return 120 + 70 * (l.level - 1)
      + 24 * least(12, coalesce((l.attrs->>'estrategia')::int,0))
      + 18 * least(12, coalesce((l.attrs->>'chakra')::int,0))
      + case l.specialty when 'barreira' then 60 when 'taijutsu' then 40
          when 'genjutsu' then 30 when 'invocacao' then 30
          when 'ninjutsu' then 20 else 0 end
      + case l.relic when 'selo_muralha' then 50 when 'punhos_pedra' then 30
          when 'manto_brasa' then 20 when 'olho_campo' then 20
          when 'tambor_investida' then 10 when 'cetro_emissario' then 10 else 0 end;
  end if;
end $$;

-- ===== chance de morte ao cair, pela desvantagem =====
create or replace function private.leader_death_chance(
  p_own numeric, p_enemy numeric) returns numeric
language sql immutable as $$
  select case
    when coalesce(p_enemy,0) <= 2 * greatest(1, coalesce(p_own,0)) then 0.10
    when coalesce(p_enemy,0) >= 6 * greatest(1, coalesce(p_own,0)) then 1.0
    when coalesce(p_enemy,0) <= 4 * greatest(1, coalesce(p_own,0))
      then 0.10 + 0.40 * (p_enemy / greatest(1,p_own) - 2) / 2
    else 0.50 + 0.50 * (p_enemy / greatest(1,p_own) - 4) / 2 end $$;

-- Resolve a queda: morte permanente ou ferido grave + notificação.
-- Devolve 'dead' ou 'wounded'.
create or replace function private.leader_resolve_fall(
  p_owner uuid, p_ordinal int, p_own numeric, p_enemy numeric,
  p_cause text) returns text
language plpgsql security definer set search_path = private, public as $$
declare l record; chance numeric; hosp int; until_ms bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  select * into l from private.leaders
   where owner = p_owner and ordinal = p_ordinal and alive for update;
  if not found then return 'dead'; end if;
  chance := private.leader_death_chance(p_own, p_enemy);
  if random() < chance then
    update private.leaders set alive = false, status = 'dead',
      died_ms = private.now_ms(), cause = p_cause, wounded_until = null
     where owner = p_owner and ordinal = p_ordinal;
    perform private.notify(p_owner, 'leader',
      '👑 ' || l.name || ' morreu em batalha',
      l.name || ' (' || private.leader_title(l.ordinal) || ') ' || p_cause
      || '. A morte é permanente: o nome entra para a linhagem e um '
      || 'sucessor nível 1 pode ser criado no Monumento do Hokage.'
      || case when chance >= 1 then
           ' A desvantagem era extrema — não havia como sobreviver.'
         else ' Era o risco de 10% ao cair em batalha.' end);
    return 'dead';
  end if;
  select coalesce((data->'b'->>'hospital')::int,0) into hosp
    from private.villages where id = l.home_v;
  until_ms := private.now_ms()
    + (12 * 3600000 / (1 + 0.25 * coalesce(hosp,0)) / greatest(speed,0.01))::bigint;
  update private.leaders set status = 'wounded', at_v = home_v,
    wounded_until = until_ms
   where owner = p_owner and ordinal = p_ordinal;
  perform private.notify(p_owner, 'leader',
    '✚ ' || l.name || ' ficou gravemente ferido',
    l.name || ' (' || private.leader_title(l.ordinal) || ') caiu em '
    || 'batalha, mas sobreviveu: foi levado para a aldeia de origem e '
    || 'fica fora de combate se recuperando até '
    || to_char(to_timestamp(until_ms/1000.0) at time zone 'America/Belem',
               'DD/MM HH24:MI')
    || ' (12h, Hospital acelera).');
  return 'wounded';
end $$;

-- ===== tick: sintonização + recuperação do ferido grave =====
create or replace function private.leader_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare l record;
begin
  update private.leaders set
    name = pending->>'name', element = pending->>'element',
    specialty = pending->>'specialty', attrs = pending->'attrs',
    relic = pending->>'relic', pending = null, attune_until = null,
    status = 'home'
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

-- ===== JSON expõe ferido grave + poder =====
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
    'power_attack', private.leader_power(l, 'attack'),
    'power_defense', private.leader_power(l, 'defense'),
    'pending', l.pending, 'died_ms', l.died_ms, 'cause', l.cause,
    'created_ms', l.created_ms) $$;

revoke all on function private.leader_power(private.leaders,text),
  private.leader_death_chance(numeric,numeric),
  private.leader_resolve_fall(uuid,int,numeric,numeric,text),
  private.leader_tick(), private.leader_json(private.leaders)
  from public, anon, authenticated;

-- ===== patches no process_due_events (âncoras do corpo atual) =====
do $$
declare def text; a text; r text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then
    raise exception '032 anchor process: private.process_due_events não existe';
  end if;
  if position('leader_resolve_fall' in def) > 0 then
    raise notice '032: process já resolve queda 90/10'; return;
  end if;

  -- atacante que cai: morte só 10% (ou desvantagem extrema)
  a := $x$          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu atacando ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor atk-fall: update dead atacando';
  end if;
  r := $x$          perform private.leader_resolve_fall(atk_leader.owner,
            atk_leader.ordinal, atk, d_raw[1] + d_raw[2] + d_raw[3],
            'caiu atacando ' || tv.name || ' (' || tv.x || '|' || tv.y || ')');$x$;
  def := replace(def, a, r);

  a := $x$            || ') caiu em batalha — morte permanente, o nome entra para a linhagem.';$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor atk-note: caiu em batalha';
  end if;
  r := $x$            || ') caiu em batalha — ' || case when exists (
              select 1 from private.leaders where owner = atk_leader.owner
                and ordinal = atk_leader.ordinal and alive)
              then 'ficou GRAVEMENTE FERIDO e foi levado para casa (90% ao cair; fora de combate até se recuperar).'
              else 'MORREU (o risco ao cair; desvantagem extrema torna a morte certa). O nome entra para a linhagem.' end;$x$;
  def := replace(def, a, r);

  -- defensor que cai: idem, razão invertida
  a := $x$          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = def_leader.owner and ordinal = def_leader.ordinal;$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor def-fall: update dead defendendo';
  end if;
  r := $x$          perform private.leader_resolve_fall(def_leader.owner,
            def_leader.ordinal, d_raw[1] + d_raw[2] + d_raw[3], atk,
            'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y || ')');$x$;
  def := replace(def, a, r);

  a := $x$            || ') caiu defendendo a aldeia — morte permanente, o nome entra para a linhagem.';$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor def-note: caiu defendendo';
  end if;
  r := $x$            || ') caiu defendendo a aldeia — ' || case when exists (
              select 1 from private.leaders where owner = def_leader.owner
                and ordinal = def_leader.ordinal and alive)
              then 'ficou GRAVEMENTE FERIDO e foi levado para casa (90% ao cair; fora de combate até se recuperar).'
              else 'MORREU (o risco ao cair; desvantagem extrema torna a morte certa). O nome entra para a linhagem.' end;$x$;
  def := replace(def, a, r);

  -- relatório ao dono do Hokage defensor aliado
  a := $x$                    || ') — morte permanente. Um sucessor pode ser criado na Torre do Hokage.'$x$;
  if position(a in def) > 0 then
    r := $x$                    || ') — ' || case when exists (
              select 1 from private.leaders where owner = def_leader.owner
                and ordinal = def_leader.ordinal and alive)
              then 'ficou gravemente ferido e foi levado para casa; fora de combate até se recuperar.'
              else 'morreu. Um sucessor pode ser criado na Torre do Hokage.' end$x$;
    def := replace(def, a, r);
  end if;

  -- battle json: outcome/chance/ferido até
  a := $x$            'fell', atk_leader_fell) end,$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor battle-atk-fell';
  end if;
  r := $x$            'fell', atk_leader_fell,
            'outcome', case when not atk_leader_fell then 'survived'
              when exists (select 1 from private.leaders
                where owner = atk_leader.owner
                  and ordinal = atk_leader.ordinal and alive)
              then 'wounded' else 'dead' end,
            'death_chance', private.leader_death_chance(atk,
              d_raw[1] + d_raw[2] + d_raw[3]),
            'wounded_until', (select wounded_until from private.leaders
              where owner = atk_leader.owner
                and ordinal = atk_leader.ordinal)) end,$x$;
  def := replace(def, a, r);

  a := $x$            'fell', def_leader_fell) end));$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor battle-def-fell';
  end if;
  r := $x$            'fell', def_leader_fell,
            'outcome', case when not def_leader_fell then 'survived'
              when exists (select 1 from private.leaders
                where owner = def_leader.owner
                  and ordinal = def_leader.ordinal and alive)
              then 'wounded' else 'dead' end,
            'death_chance', private.leader_death_chance(
              d_raw[1] + d_raw[2] + d_raw[3], atk),
            'wounded_until', (select wounded_until from private.leaders
              where owner = def_leader.owner
                and ordinal = def_leader.ordinal)) end));$x$;
  def := replace(def, a, r);

  -- retorno bem-sucedido de batalha: +1 nível (teto 10) + notificação
  a := $x$      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'home', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
      end if;$x$;
  if position(a in def) = 0 then
    raise exception '032 anchor leader-return: status home marching';
  end if;
  r := $x$      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        with old as (select ordinal, name, level from private.leaders
                      where owner = m.owner and alive and status = 'marching'),
        upd as (update private.leaders set status = 'home', at_v = m.to_v,
                  level = case when coalesce((m.meta->>'leader_recall')::boolean,false)
                                or coalesce((m.meta->>'conquest_return')::boolean,false)
                                or coalesce((m.meta->>'stationed_return')::boolean,false)
                                or coalesce((m.meta->>'abandoned_support_return')::boolean,false)
                               then level else least(10, level + 1) end
                 where owner = m.owner and alive and status = 'marching'
                 returning ordinal, name, level)
        select private.notify(m.owner, 'leader',
          '👑 ' || upd.name || ' subiu para o nível ' || upd.level,
          upd.name || ' (' || private.leader_title(upd.ordinal)
          || ') retornou da batalha e evoluiu: nível ' || old.level
          || ' → ' || upd.level || ' (máximo 10). Pontos de atributo: '
          || (3 * upd.level) || ' no total — redistribua no Monumento.')
          into leader_note
          from old join upd on upd.ordinal = old.ordinal
         where upd.level > old.level;
      end if;$x$;
  def := replace(def, a, r);

  -- notas sem XP
  def := replace(def, $x$|| ') liderou o ataque, sobreviveu e ganhou '
            || atk_xp_gain || ' XP.';$x$,
    $x$|| ') liderou o ataque e sobreviveu — ao retornar para casa, sobe +1 nível (máximo 10).';$x$);
  def := replace(def, $x$|| ') defendeu a aldeia, sobreviveu e ganhou '
            || def_xp_gain || ' XP.';$x$,
    $x$|| ') defendeu a aldeia e sobreviveu.';$x$);
  def := replace(def, $x$|| '), sobreviveu e ganhou ' || def_xp_gain || ' XP.' end,$x$,
    $x$|| '), sobreviveu.' end,$x$);

  execute def;
  raise notice '032: process com queda 90/10 + desvantagem extrema + nível no retorno';
end $$;
