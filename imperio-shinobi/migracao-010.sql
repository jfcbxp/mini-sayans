-- Império Shinobi — migração 010: Torre do Hokage + HOKAGE (sucessão)
-- Edifício novo "monument" (Torre do Hokage): requer Torre (main) 5,
-- custo base 300/250/200, tempo base 45, pop 10/nível, máximo 5.
-- Aldeias existentes sem a chave b.monument contam nível 0 (build cria a
-- chave; pontos/mapa tratam ausência como 0). Nada é apagado.
--
-- HOKAGE: um vivo por jogador. Criação (leader_create) exige Torre do
-- Hokage >= 1 na aldeia, custa 500/500/500 da aldeia (ritual imediato,
-- inclusive o primeiro) e nasce nível 1 com 3 pontos de atributo.
-- Atributos forca/chakra/estrategia/velocidade: cada um 0..12, soma
-- <= 3*nível. Nome 2..24. Elemento fogo/agua/terra/raio/vento,
-- especialidade ninjutsu/taijutsu/genjutsu/barreira/invocacao, relíquia
-- manto_brasa/lamina_vendaval/punhos_pedra/selo_muralha/tambor_investida/
-- olho_campo/cetro_emissario/martelo_cerco.
-- leader_configure (só em casa, status home): trocar só nome/atributos é
-- imediato; trocar elemento/especialidade/relíquia é SINTONIZAÇÃO: fica
-- pending, status attuning por 2h (não marcha nem configura), cooldown
-- de 24h desde o início para nova sintonização; o pending inteiro
-- (nome/atributos inclusos) aplica preguiçosamente via private.leader_tick
-- (get_state/process_due_events/RPCs do HOKAGE). Exige Torre do Hokage
-- >= 1 na aldeia para sintonizar.
-- MORTE PERMANENTE: HOKAGE que cai em batalha morre de vez (status dead,
-- alive=false, died_ms/cause gravados). Não há ressurreição. O sucessor é um
-- NOVO HOKAGE nível 1 com ordinal seguinte (1, 2, 3...), criado de novo
-- na Torre do Hokage pelo mesmo custo. Título automático pelo ordinal:
-- Primeiro/Segundo/.../Décimo Hokage, depois "N.º Hokage".
-- get_state expõe leader (vivo ou null), leader_lineage (todos, vivos e
-- mortos, por ordinal) e next_ordinal.
-- Marcha: public.march ganha p_leader boolean default false (a versão de
-- 5 args é dropada p/ não ambiguar no PostgREST). HOKAGE só marcha em
-- ataque/apoio saindo de onde está em casa (status home, at_v = origem);
-- velocidade é a das tropas (HOKAGE sozinho: spd 10). meta {"leader":true}.
-- leader_recall(): HOKAGE apoiando (supporting) volta sozinho p/ a aldeia
-- de origem (home_v) em marcha return meta leader, spd 10; as tropas de
-- apoio já fundidas na aldeia apoiada NÃO voltam com ele.
-- Batalha (process_due_events, base 008; Sannin/moral/sorte intactos):
-- atacante com HOKAGE: ataque das tropas *(1+buff até +30%) + poder
-- pessoal; defensor com HOKAGE presente na aldeia alvo (em casa ou
-- apoiando; se houver vários, defende o de maior nível): defesa
-- *(1+buff até +26%) + poder pessoal, antes do fator de muralha.
-- XP = baixas inimigas causadas, teto 100/batalha, p/ os dois lados;
-- nível sobe com XP acumulado >= 50*nível*(nível+1) (nível 2 aos 100,
-- 3 aos 300, 4 aos 600...), teto nível 20; pontos = 3*nível p/
-- redistribuir no leader_configure. Chance de cair =
-- min(60%, 65% * fração de perda do próprio lado), reduzida por
-- velocidade (-3% relativo/ponto, teto -30%) e olho_campo (-15%
-- relativo). Se sobrevive, volta com a marcha de retorno mesmo com as
-- tropas zeradas (tropas vazias; carrega até 100 de saque se venceu).
-- Apoio estacionado de aldeia abandonada: inalterado.
-- battle json ganha leader.attacker/defender {name,title,ordinal,
-- element,specialty,relic,level,xp_gain,fell} ou null, p/ o motor.

-- ===== edifício monument (Torre do Hokage) =====

create or replace function private.buildings() returns jsonb language sql immutable as $$
  select '{"main":{"max":30,"cost":[90,80,70],"t":25,"pop":5},
           "barracks":{"max":25,"cost":[200,170,90],"t":30,"pop":7,"req":{"main":3}},
           "wood":{"max":30,"cost":[50,60,40],"t":15,"pop":5},
           "clay":{"max":30,"cost":[65,50,40],"t":15,"pop":5},
           "iron":{"max":30,"cost":[75,65,70],"t":18,"pop":6},
           "farm":{"max":30,"cost":[45,40,30],"t":15,"pop":0},
           "warehouse":{"max":30,"cost":[60,50,40],"t":16,"pop":0},
           "wall":{"max":20,"cost":[50,100,20],"t":25,"pop":5,"req":{"barracks":1}},
           "monument":{"max":5,"cost":[300,250,200],"t":45,"pop":10,"req":{"main":5}}}'::jsonb $$;

create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0}'::jsonb,
    'troops', '{"genin":30,"chunin":0,"jonin":0,"anbu":0,"sannin":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100) $$;

create or replace function private.village_points(d jsonb) returns int
language sql immutable as $$
  select coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)::int
    from jsonb_each_text(coalesce(d->'b','{}'::jsonb)) e
    where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument')
      and e.value ~ '^-?[0-9]+$'), 0) $$;
revoke all on function private.village_points(jsonb) from public, anon, authenticated;

-- ===== tabela de HOKAGEs (vivos e linhagem morta na mesma tabela) =====

create table if not exists private.leaders(
  owner uuid not null references private.players(user_id) on delete cascade,
  ordinal int not null check (ordinal >= 1),
  alive boolean not null default true,
  home_v bigint not null references private.villages(id),
  at_v bigint references private.villages(id),
  name text not null check (char_length(btrim(name)) between 2 and 24),
  element text not null check (element in ('fogo','agua','terra','raio','vento')),
  specialty text not null
    check (specialty in ('ninjutsu','taijutsu','genjutsu','barreira','invocacao')),
  attrs jsonb not null
    default '{"forca":0,"chakra":0,"estrategia":0,"velocidade":0}'::jsonb,
  relic text not null check (relic in ('manto_brasa','lamina_vendaval','punhos_pedra',
    'selo_muralha','tambor_investida','olho_campo','cetro_emissario','martelo_cerco')),
  level int not null default 1 check (level between 1 and 20),
  xp int not null default 0 check (xp >= 0),
  status text not null default 'home'
    check (status in ('home','marching','supporting','attuning','dead')),
  attune_until bigint,
  cooldown_until bigint,
  pending jsonb,
  died_ms bigint,
  cause text,
  created_ms bigint not null default (private.now_ms()),
  primary key (owner, ordinal),
  check ((alive and status <> 'dead') or (not alive and status = 'dead')));
create unique index if not exists leaders_one_alive_idx
  on private.leaders(owner) where alive;
create index if not exists leaders_at_idx
  on private.leaders(at_v, status) where alive;
alter table private.leaders enable row level security;
revoke all on private.leaders from public, anon, authenticated;

-- ===== helpers do HOKAGE =====

create or replace function private.leader_title(p_ordinal int) returns text
language sql immutable as $$
  select case p_ordinal
    when 1 then 'Primeiro Hokage' when 2 then 'Segundo Hokage'
    when 3 then 'Terceiro Hokage' when 4 then 'Quarto Hokage'
    when 5 then 'Quinto Hokage' when 6 then 'Sexto Hokage'
    when 7 then 'Sétimo Hokage' when 8 then 'Oitavo Hokage'
    when 9 then 'Nono Hokage' when 10 then 'Décimo Hokage'
    else p_ordinal::text || '.º Hokage' end $$;

create or replace function private.leader_attrs_ok(p_attrs jsonb, p_budget int)
returns boolean language plpgsql immutable as $$
declare k text; total int := 0;
begin
  if p_attrs is null or jsonb_typeof(p_attrs) <> 'object' then return false; end if;
  for k in select jsonb_object_keys(p_attrs) loop
    if k not in ('forca','chakra','estrategia','velocidade') then return false; end if;
    if (p_attrs->>k) !~ '^[0-9]+$' or (p_attrs->>k)::int > 12 then return false; end if;
    total := total + (p_attrs->>k)::int;
  end loop;
  return total <= p_budget;
end $$;

create or replace function private.leader_attrs_norm(p_attrs jsonb) returns jsonb
language sql immutable as $$
  select jsonb_build_object(
    'forca', coalesce((p_attrs->>'forca')::int,0),
    'chakra', coalesce((p_attrs->>'chakra')::int,0),
    'estrategia', coalesce((p_attrs->>'estrategia')::int,0),
    'velocidade', coalesce((p_attrs->>'velocidade')::int,0)) $$;

-- Buff do HOKAGE sobre as tropas do lado (fração; teto ataque +30%,
-- defesa +26%). Componentes:
--   nível:        atk 4% +1%/nível acima do 1 (teto 12%)
--                 def 3% +1%/nível acima do 1 (teto 10%)
--   atributos:    atk forca 0,8%/pt (teto 8%) + chakra 0,4%/pt (teto 4%)
--                 def estrategia 0,8%/pt (teto 8%) + chakra 0,3%/pt (teto 3%)
--                 velocidade não dá buff: reduz a chance de cair
--   especialidade atk/def: ninjutsu 4/1, taijutsu 3/3, genjutsu 2/4,
--                 barreira 1/5, invocacao 3/2 (%)
--   relíquia atk/def (%): manto_brasa 3/1, lamina_vendaval 4/0,
--                 punhos_pedra 2/2, selo_muralha 0/4, tambor_investida
--                 2,5/0,5, olho_campo 1/2, cetro_emissario 1,5/1,5,
--                 martelo_cerco 3,5/0
--   elemento atk/def (%): fogo 2/0, raio 1,5/0,5, vento 1/1,
--                 agua 0,5/1,5, terra 0/2
-- Soma bruta máxima passa do teto de propósito: o least() final garante
-- que nenhum HOKAGE, por mais otimizado, passe de +30% / +26%.
create or replace function private.leader_buff(l private.leaders, p_side text)
returns numeric language plpgsql immutable as $$
declare b numeric;
begin
  if p_side = 'attack' then
    b := least(0.12, 0.04 + 0.01 * (l.level - 1))
       + least(0.08, 0.008 * coalesce((l.attrs->>'forca')::int,0))
       + least(0.04, 0.004 * coalesce((l.attrs->>'chakra')::int,0))
       + case l.specialty when 'ninjutsu' then 0.04 when 'taijutsu' then 0.03
           when 'genjutsu' then 0.02 when 'barreira' then 0.01
           when 'invocacao' then 0.03 else 0 end
       + case l.relic when 'manto_brasa' then 0.03 when 'lamina_vendaval' then 0.04
           when 'punhos_pedra' then 0.02 when 'selo_muralha' then 0
           when 'tambor_investida' then 0.025 when 'olho_campo' then 0.01
           when 'cetro_emissario' then 0.015 when 'martelo_cerco' then 0.035 else 0 end
       + case l.element when 'fogo' then 0.02 when 'raio' then 0.015
           when 'vento' then 0.01 when 'agua' then 0.005 else 0 end;
    return least(0.30, b);
  else
    b := least(0.10, 0.03 + 0.01 * (l.level - 1))
       + least(0.08, 0.008 * coalesce((l.attrs->>'estrategia')::int,0))
       + least(0.03, 0.003 * coalesce((l.attrs->>'chakra')::int,0))
       + case l.specialty when 'ninjutsu' then 0.01 when 'taijutsu' then 0.03
           when 'genjutsu' then 0.04 when 'barreira' then 0.05
           when 'invocacao' then 0.02 else 0 end
       + case l.relic when 'manto_brasa' then 0.01 when 'lamina_vendaval' then 0
           when 'punhos_pedra' then 0.02 when 'selo_muralha' then 0.04
           when 'tambor_investida' then 0.005 when 'olho_campo' then 0.02
           when 'cetro_emissario' then 0.015 when 'martelo_cerco' then 0 else 0 end
       + case l.element when 'terra' then 0.02 when 'agua' then 0.015
           when 'vento' then 0.01 when 'raio' then 0.005 else 0 end;
    return least(0.26, b);
  end if;
end $$;

-- Poder pessoal do HOKAGE (somado depois do buff das tropas).
-- Ataque: 120 + 60/nível acima do 1 + 25/forca + 15/chakra
--   + especialidade (taijutsu 60, ninjutsu/invocacao 40, genjutsu 20)
--   + relíquia (punhos_pedra 50, lamina_vendaval/martelo_cerco 40,
--     manto_brasa 30, tambor_investida 20, olho_campo/cetro_emissario 10).
-- Defesa: 100 + 50/nível acima do 1 + 20/estrategia + 15/chakra
--   + especialidade (barreira 60, taijutsu 40, genjutsu/invocacao 30,
--     ninjutsu 20)
--   + relíquia (selo_muralha 50, punhos_pedra 30, manto_brasa/olho_campo
--     20, tambor_investida/cetro_emissario 10).
-- Atributo conta no máximo 12 (teto da validação).
create or replace function private.leader_power(l private.leaders, p_side text)
returns numeric language plpgsql immutable as $$
begin
  if p_side = 'attack' then
    return 120 + 60 * (l.level - 1)
      + 25 * least(12, coalesce((l.attrs->>'forca')::int,0))
      + 15 * least(12, coalesce((l.attrs->>'chakra')::int,0))
      + case l.specialty when 'taijutsu' then 60 when 'ninjutsu' then 40
          when 'invocacao' then 40 when 'genjutsu' then 20 else 0 end
      + case l.relic when 'punhos_pedra' then 50 when 'lamina_vendaval' then 40
          when 'martelo_cerco' then 40 when 'manto_brasa' then 30
          when 'tambor_investida' then 20 when 'olho_campo' then 10
          when 'cetro_emissario' then 10 else 0 end;
  else
    return 100 + 50 * (l.level - 1)
      + 20 * least(12, coalesce((l.attrs->>'estrategia')::int,0))
      + 15 * least(12, coalesce((l.attrs->>'chakra')::int,0))
      + case l.specialty when 'barreira' then 60 when 'taijutsu' then 40
          when 'genjutsu' then 30 when 'invocacao' then 30
          when 'ninjutsu' then 20 else 0 end
      + case l.relic when 'selo_muralha' then 50 when 'punhos_pedra' then 30
          when 'manto_brasa' then 20 when 'olho_campo' then 20
          when 'tambor_investida' then 10 when 'cetro_emissario' then 10 else 0 end;
  end if;
end $$;

-- Aplica sintonizações vencidas (pending -> campos, status home).
create or replace function private.leader_tick() returns void
language sql security definer set search_path = private, public as $$
  update private.leaders set
    name = pending->>'name', element = pending->>'element',
    specialty = pending->>'specialty', attrs = pending->'attrs',
    relic = pending->>'relic', pending = null, attune_until = null,
    status = 'home'
  where alive and status = 'attuning' and pending is not null
    and attune_until <= private.now_ms() $$;

-- XP acumulado; sobe de nível ao cruzar 50*nível*(nível+1), teto 20.
create or replace function private.leader_grant_xp(
  p_owner uuid, p_ordinal int, p_gain int) returns int
language plpgsql security definer set search_path = private, public as $$
declare l record; lvl int;
begin
  select * into l from private.leaders
   where owner = p_owner and ordinal = p_ordinal and alive for update;
  if not found then return 1; end if;
  lvl := l.level;
  while lvl < 20 and l.xp + greatest(0, p_gain) >= 50 * lvl * (lvl + 1) loop
    lvl := lvl + 1;
  end loop;
  update private.leaders set xp = xp + greatest(0, p_gain), level = lvl
   where owner = p_owner and ordinal = p_ordinal;
  return lvl;
end $$;

create or replace function private.leader_json(l private.leaders) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'ordinal', l.ordinal, 'title', private.leader_title(l.ordinal),
    'name', l.name, 'element', l.element, 'specialty', l.specialty,
    'attrs', l.attrs, 'relic', l.relic, 'level', l.level, 'xp', l.xp,
    'xp_next', case when l.level >= 20 then null
                    else 50 * l.level * (l.level + 1) end,
    'points_budget', 3 * l.level,
    'points_used', coalesce((select sum(value::int)
                               from jsonb_each_text(l.attrs)), 0),
    'status', l.status, 'alive', l.alive,
    'home_v', l.home_v, 'at_v', l.at_v,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'pending', l.pending, 'died_ms', l.died_ms, 'cause', l.cause,
    'created_ms', l.created_ms) $$;

revoke all on function private.leader_title(int),
  private.leader_attrs_ok(jsonb,int), private.leader_attrs_norm(jsonb),
  private.leader_buff(private.leaders,text),
  private.leader_power(private.leaders,text), private.leader_tick(),
  private.leader_grant_xp(uuid,int,int), private.leader_json(private.leaders)
  from public, anon, authenticated;

-- ===== RPCs do HOKAGE =====

create or replace function public.leader_create(
  p_village bigint, p_name text, p_element text, p_specialty text,
  p_attrs jsonb, p_relic text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; ord int; l private.leaders%rowtype;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  perform private.leader_tick();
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
  -- ritual de sucessão/criação: 500/500/500 da aldeia do monumento
  if (v.data->'res'->>0)::numeric < 500 or (v.data->'res'->>1)::numeric < 500
     or (v.data->'res'->>2)::numeric < 500 then
    raise exception 'recursos insuficientes: o ritual custa 500/500/500'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric - 500, (v.data->'res'->>1)::numeric - 500,
    (v.data->'res'->>2)::numeric - 500]));
  update private.villages set data = v.data where id = v.id;
  select coalesce(max(ordinal),0) + 1 into ord
    from private.leaders where owner = uid;
  insert into private.leaders(owner, ordinal, alive, home_v, at_v, name,
      element, specialty, attrs, relic, level, xp, status)
    values (uid, ord, true, v.id, v.id, btrim(p_name), p_element, p_specialty,
      private.leader_attrs_norm(p_attrs), p_relic, 1, 0, 'home')
    returning * into l;
  return jsonb_build_object('ok', true, 'leader', private.leader_json(l));
end $$;

create or replace function public.leader_configure(
  p_village bigint, p_name text, p_element text, p_specialty text,
  p_attrs jsonb, p_relic text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; l private.leaders%rowtype;
  identity_change boolean; now bigint := private.now_ms();
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  perform private.leader_tick();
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
      attrs = private.leader_attrs_norm(p_attrs)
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
      'relic', p_relic)
   where owner = uid and ordinal = l.ordinal returning * into l;
  return jsonb_build_object('ok', true, 'attuning', true,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'leader', private.leader_json(l));
end $$;

create or replace function public.leader_recall() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); l private.leaders%rowtype;
  fv record; tv record; dist numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  perform private.leader_tick();
  select * into l from private.leaders where owner = uid and alive for update;
  if not found then raise exception 'nenhum HOKAGE vivo'; end if;
  if l.status <> 'supporting' then
    raise exception 'HOKAGE não está apoiando outra aldeia'; end if;
  select * into fv from private.villages where id = l.at_v;
  select * into tv from private.villages where id = l.home_v;
  dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
  arrive := private.now_ms() + (dist * 10 * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
    values (uid, l.at_v, l.home_v, 'return', '{}'::jsonb,
      private.now_ms(), arrive,
      jsonb_build_object('leader', true, 'leader_recall', true))
    returning id into mid;
  update private.leaders set status = 'marching'
   where owner = uid and ordinal = l.ordinal;
  return jsonb_build_object('ok', true, 'march', mid, 'arrive', arrive);
end $$;

revoke all on function public.leader_create(bigint,text,text,text,jsonb,text),
  public.leader_configure(bigint,text,text,text,jsonb,text),
  public.leader_recall() from public, anon;
grant execute on function public.leader_create(bigint,text,text,text,jsonb,text),
  public.leader_configure(bigint,text,text,text,jsonb,text),
  public.leader_recall() to authenticated;

-- ===== build (base 008; nível ausente conta 0 e a chave é criada) =====

create or replace function public.build(p_village bigint, p_building text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; cfg jsonb := private.buildings()->p_building;
  lvl int; cost numeric[]; dur numeric; start_ms bigint; k text;
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found or cfg is null then raise exception 'aldeia/edifício inválido'; end if;
  v.data := private.tick_data(v.data);
  if not (coalesce(v.data->'b','{}'::jsonb) ? p_building) then
    v.data := jsonb_set(v.data, array['b',p_building], to_jsonb(0));
  end if;
  lvl := coalesce((v.data->'b'->>p_building)::int,0)
       + (select count(*) from jsonb_array_elements(v.data->'buildQ') q where q->>'b' = p_building);
  if lvl >= (cfg->>'max')::int then raise exception 'nível máximo'; end if;
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if coalesce((v.data->'b'->>k)::int,0) < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  if coalesce((cfg->>'pop')::int,0) > 0
     and private.pop_used(v.id, v.data) + (cfg->>'pop')::int > private.farm_cap(v.data)
  then raise exception 'população insuficiente — melhore a Fazenda'; end if;
  cost := array[round((cfg->'cost'->>0)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>1)::numeric * power(1.26,lvl)),
                round((cfg->'cost'->>2)::numeric * power(1.26,lvl))];
  if (v.data->'res'->>0)::numeric < cost[1] or (v.data->'res'->>1)::numeric < cost[2]
     or (v.data->'res'->>2)::numeric < cost[3] then raise exception 'recursos insuficientes'; end if;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric-cost[1], (v.data->'res'->>1)::numeric-cost[2],
    (v.data->'res'->>2)::numeric-cost[3]]));
  dur := (cfg->>'t')::numeric * 60 * power(1.2,lvl)
       * power(1.05, -coalesce((v.data->'b'->>'main')::int,1)) / speed;
  start_ms := coalesce((select max((q->>'end')::bigint)
    from jsonb_array_elements(v.data->'buildQ') q), private.now_ms());
  v.data := jsonb_set(v.data, '{buildQ}', (v.data->'buildQ') ||
    jsonb_build_array(jsonb_build_object('b',p_building,'end',start_ms + (dur*1000)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok', true, 'ends', start_ms + (dur*1000)::bigint);
end $$;
revoke all on function public.build(bigint,text) from public, anon;
grant execute on function public.build(bigint,text) to authenticated;

-- ===== march 6 args (base 006; dropa a de 5 args) =====

drop function if exists public.march(bigint,int,int,text,jsonb);
create or replace function public.march(p_village bigint, p_x int, p_y int,
  p_kind text, p_troops jsonb, p_leader boolean default false) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target_id bigint; target_owner uuid;
  k text; dist numeric; spd numeric; arrive bigint; mid bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  support jsonb := jsonb_build_object('genin',0,'supporters',0);
  troops_total int; l_ord int;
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
  select id, owner into target_id, target_owner from private.villages where x = p_x and y = p_y;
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
  spd := coalesce(spd, 10); -- HOKAGE sozinho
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
  return jsonb_build_object('ok', true, 'march', mid, 'arrive', arrive,
    'distance', dist, 'leader', coalesce(p_leader,false),
    'abandoned_support', support);
end $$;
revoke all on function public.march(bigint,int,int,text,jsonb,boolean) from public, anon;
grant execute on function public.march(bigint,int,int,text,jsonb,boolean) to authenticated;

-- ===== process_due_events (cópia da 008 + HOKAGE) =====

create or replace function private.process_due_events() returns int
language plpgsql security definer set search_path = private, public as $$
declare m record; fv record; tv record; troops jsonb; k text;
  atk numeric; def numeric; win boolean; ratio numeric;
  atk_loss numeric; def_loss numeric; survivors jsonb; loot_cap numeric;
  loot numeric[]; total numeric; dist numeric; spd numeric; n int := 0;
  speed numeric := (select world_speed from private.game_config where id = 1);
  stationed jsonb; entry jsonb; support_total int; support_survivors int;
  support_homes int; own_total int; support_note text; linked_done boolean;
  surv_n int; sannin_note text := '';
  -- parâmetros reais da batalha p/ o motor top-down (migration 004)
  def_troops_before jsonb; battle jsonb; luck_f numeric; morale_f numeric; atk_pts numeric; def_pts numeric;
  atk_owner_name text; def_owner_name text;
  atk_leader private.leaders%rowtype; def_leader private.leaders%rowtype;
  atk_leader_fell boolean; def_leader_fell boolean; atk_leader_back boolean;
  atk_xp_gain int; def_xp_gain int; leader_note text;
  atk_total_n int; atk_surv_n int; def_surv_n int; fall_p numeric;
begin
  perform private.leader_tick();
  for m in select * from private.marches
            where not done and arrive_ms <= private.now_ms()
            order by arrive_ms, id for update skip locked loop
    update private.marches set done = true where id = m.id;
    select * into fv from private.villages where id = m.from_v for update;
    select * into tv from private.villages where id = m.to_v for update;
    fv.data := private.tick_data(fv.data); tv.data := private.tick_data(tv.data);
    if fv.owner is null then fv.data := jsonb_set(fv.data,'{trainQ}','[]'::jsonb); end if;
    if tv.owner is null then tv.data := jsonb_set(tv.data,'{trainQ}','[]'::jsonb); end if;
    troops := m.troops;
    if m.kind = 'return' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>0)::numeric + coalesce((m.loot->>0)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>1)::numeric + coalesce((m.loot->>1)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>2)::numeric + coalesce((m.loot->>2)::numeric,0))]));
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'home', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
      end if;
    elsif m.kind = 'spy' then
      -- Espionagem estilo TW: só ANBU defensor mata ANBU; defensor com o dobro
      -- anula (todos morrem, sem relatório); moral/noite/sorte não afetam.
      -- Sobreviventes: >=1 tropas; >=50% recursos; >=70% construções; >90% tropas fora.
      declare atk_anbu int := coalesce((troops->>'anbu')::int,0);
        def_anbu int := coalesce((tv.data->'troops'->>'anbu')::int,0);
        surv int; frac numeric; intel text; away text;
      begin
        if def_anbu >= 2 * atk_anbu and def_anbu > 0 then surv := 0;
        elsif def_anbu = 0 then surv := atk_anbu;
        else surv := greatest(0, floor(atk_anbu *
          (1 - power(def_anbu::numeric / (2 * atk_anbu), 1.5)))::int);
        end if;
        frac := case when atk_anbu > 0 then surv::numeric / atk_anbu else 0 end;
        if surv = 0 then
          perform private.report(m.owner, 'ANBU capturado',
            'Seus ' || atk_anbu || ' ANBU foram pegos espionando ' || tv.name
            || ' (' || tv.x || '|' || tv.y || ') e nenhum voltou. Sem relatório.');
          if tv.owner is not null then
            perform private.report(tv.owner, 'Espião capturado',
              'Seus ANBU capturaram ' || atk_anbu || ' espião(ões) de ' || fv.name
              || ' (' || fv.x || '|' || fv.y || ').');
          end if;
        else
          intel := tv.name || ' (' || tv.x || '|' || tv.y || ') — Tropas em casa: '
            || (tv.data->'troops')::text;
          if frac >= 0.50 then
            intel := intel || ' · Recursos: ' || (tv.data->'res')::text; end if;
          if frac >= 0.70 then
            intel := intel || ' · Construções: ' || (tv.data->'b')::text; end if;
          if frac > 0.90 then
            select coalesce(string_agg(mm.kind || ' ' || mm.troops::text
              || ' chega ' || to_char(to_timestamp(mm.arrive_ms/1000.0),'DD/MM HH24:MI'), '; '),
              'nenhuma') into away
              from private.marches mm
             where not mm.done and (mm.from_v = tv.id or mm.to_v = tv.id);
            intel := intel || ' · Tropas fora/marchas: ' || away; end if;
          perform private.report(m.owner, 'Relatório de espionagem',
            intel || '. ANBU: ' || surv || '/' || atk_anbu
            || ' sobreviveram. Sem dano causado.');
          if surv < atk_anbu and tv.owner is not null then
            perform private.report(tv.owner, 'Espionagem detectada',
              'Seus ANBU mataram ' || (atk_anbu - surv) || ' espião(ões) de '
              || fv.name || ' (' || fv.x || '|' || fv.y || '), mas alguns escaparam.');
          end if;
          dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
          values (m.owner, m.to_v, m.from_v, 'return',
            jsonb_build_object('anbu', surv), private.now_ms(),
            private.now_ms() + (dist * 9 * 60000 / speed)::bigint);
        end if;
      end;
    elsif m.kind = 'support' and coalesce((m.meta->>'abandoned_support')::boolean,false) then
      select done into linked_done from private.marches
       where id = (m.meta->>'linked_march')::bigint;
      if linked_done is distinct from false then
        -- ataque ligado já resolveu: apoio volta direto para casa
        dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
        insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
        values (null, m.to_v, m.from_v, 'return', troops, private.now_ms(),
          private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
          jsonb_build_object('abandoned_support_return', true));
      else
        stationed := coalesce(tv.data->'stationed_support','[]'::jsonb)
          || jsonb_build_array(jsonb_build_object(
            'from_v', m.from_v, 'from_x', fv.x, 'from_y', fv.y,
            'troops', troops, 'linked_march', (m.meta->>'linked_march')::bigint,
            'arrive_ms', m.arrive_ms));
        tv.data := jsonb_set(tv.data, '{stationed_support}', stationed);
      end if;
    elsif m.kind = 'support' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'supporting', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
        perform private.report(tv.owner, 'Apoio chegou',
          'Reforços chegaram a ' || tv.name || ' com o HOKAGE '
          || coalesce((select name || ' (' || private.leader_title(ordinal) || ')'
                         from private.leaders where owner = m.owner and alive), '')
          || ' apoiando a aldeia.');
        if tv.owner is distinct from m.owner then
          perform private.report(m.owner, 'HOKAGE em apoio',
            'Seu HOKAGE chegou a ' || tv.name || ' (' || tv.x || '|' || tv.y
            || ') e está apoiando a aldeia. Use leader_recall para chamá-lo de volta.');
        end if;
      else
        perform private.report(tv.owner, 'Apoio chegou', 'Reforços chegaram a ' || tv.name || '.');
      end if;
    else
      stationed := coalesce(tv.data->'stationed_support','[]'::jsonb);
      support_total := coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
        from jsonb_array_elements(stationed) s),0);
      support_homes := jsonb_array_length(stationed);
      own_total := coalesce((select sum(value::int) from jsonb_each_text(tv.data->'troops')),0);
      atk_leader := null; def_leader := null;
      atk_leader_fell := false; def_leader_fell := false; atk_leader_back := false;
      atk_xp_gain := 0; def_xp_gain := 0; leader_note := '';
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        select * into atk_leader from private.leaders
         where owner = m.owner and alive and status = 'marching' for update;
      end if;
      -- defende o HOKAGE vivo de maior nível presente na aldeia alvo
      -- (em casa ou apoiando), desde que não seja o do atacante
      select * into def_leader from private.leaders
       where alive and status in ('home','supporting') and at_v = tv.id
         and owner is distinct from m.owner
       order by level desc, ordinal limit 1 for update;
      atk := 0; def := 20 + 50 * (tv.data->'b'->>'wall')::int;
      for k in select jsonb_object_keys(troops) loop
        atk := atk + (private.units()->k->>'atk')::numeric * (troops->>k)::int; end loop;
      if atk_leader.owner is not null then
        atk := atk * (1 + private.leader_buff(atk_leader, 'attack'))
             + private.leader_power(atk_leader, 'attack');
      end if;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        def := def + coalesce((private.units()->k->>'def')::numeric,10) * (tv.data->'troops'->>k)::int; end loop;
      def := def + 25 * support_total;
      if def_leader.owner is not null then
        def := def * (1 + private.leader_buff(def_leader, 'defense'))
             + private.leader_power(def_leader, 'defense');
      end if;
      def := def * power(1.037, (tv.data->'b'->>'wall')::int);
      def_troops_before := tv.data->'troops';
      luck_f := 0.75 + random() * 0.5;
      -- moral (fórmula do protótipo local): abandonada/própria = 100%;
      -- jogador menor: min(1, max(0.30, 3*pts_def/pts_atk + 0.3))
      if tv.owner is null or tv.owner = m.owner then morale_f := 1;
      else
        select coalesce(sum(private.village_points(vv.data)),0) into atk_pts
          from private.villages vv where vv.owner = m.owner;
        def_pts := private.village_points(tv.data);
        morale_f := least(1, greatest(0.30, 3 * def_pts / greatest(1,atk_pts) + 0.3));
      end if;
      atk := atk * luck_f * morale_f;
      win := atk > def; ratio := case when win then def / nullif(atk,0) else atk / nullif(def,0) end;
      atk_loss := case when win then power(ratio, 1.5) else 1 end;
      def_loss := case when win then 1 else power(ratio, 1.5) end;
      survivors := '{}'::jsonb; loot_cap := 0;
      for k in select jsonb_object_keys(troops) loop
        survivors := jsonb_set(survivors, array[k],
          to_jsonb(floor((troops->>k)::int * (1 - atk_loss))::int));
        loot_cap := loot_cap + floor((troops->>k)::int * (1 - atk_loss))
          * (private.units()->k->>'loot')::numeric;
      end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(floor((tv.data->'troops'->>k)::int * (1 - def_loss))::int));
      end loop;
      -- apoio estacionado: mesma fração de perda; sobrevivente volta p/ casa
      support_survivors := 0;
      for entry in select value from jsonb_array_elements(stationed) loop
        surv_n := floor(coalesce((entry->'troops'->>'genin')::int,0) * (1 - def_loss))::int;
        support_survivors := support_survivors + surv_n;
        if surv_n > 0 then
          dist := sqrt(power(tv.x - (entry->>'from_x')::int,2)
                     + power(tv.y - (entry->>'from_y')::int,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
          values (null, tv.id, (entry->>'from_v')::bigint, 'return',
            jsonb_build_object('genin', surv_n), private.now_ms(),
            private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
            jsonb_build_object('abandoned_support_return', true));
        end if;
      end loop;
      tv.data := jsonb_set(tv.data, '{stationed_support}', '[]'::jsonb);
      -- HOKAGE: XP por baixas inimigas (teto 100/batalha), chance de cair
      -- proporcional à perda do próprio lado (teto 60%, velocidade reduz
      -- até 30% relativo, olho_campo -15% relativo). Morte é PERMANENTE.
      atk_total_n := (select coalesce(sum(value::int),0) from jsonb_each_text(troops));
      atk_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(survivors));
      def_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'));
      if atk_leader.owner is not null then
        atk_xp_gain := least(100, greatest(0,
          own_total + support_total - def_surv_n - support_survivors));
        atk_leader.level := private.leader_grant_xp(
          atk_leader.owner, atk_leader.ordinal, atk_xp_gain);
        atk_leader.xp := atk_leader.xp + atk_xp_gain;
        fall_p := least(0.60, 0.65 * atk_loss)
          * (1 - least(0.30, 0.03 * coalesce((atk_leader.attrs->>'velocidade')::int,0)))
          * case when atk_leader.relic = 'olho_campo' then 0.85 else 1 end;
        atk_leader_fell := random() < fall_p;
        if atk_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu atacando ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal)
            || ') caiu em batalha — morte permanente, o nome entra para a linhagem.';
        else
          atk_leader_back := true;
          update private.leaders set at_v = tv.id
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          loot_cap := loot_cap + 100; -- o próprio HOKAGE carrega saque
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal) || ') liderou o ataque, sobreviveu e ganhou '
            || atk_xp_gain || ' XP.';
        end if;
      end if;
      if def_leader.owner is not null then
        def_xp_gain := least(100, greatest(0, atk_total_n - atk_surv_n));
        def_leader.level := private.leader_grant_xp(
          def_leader.owner, def_leader.ordinal, def_xp_gain);
        def_leader.xp := def_leader.xp + def_xp_gain;
        fall_p := least(0.60, 0.65 * def_loss)
          * (1 - least(0.30, 0.03 * coalesce((def_leader.attrs->>'velocidade')::int,0)))
          * case when def_leader.relic = 'olho_campo' then 0.85 else 1 end;
        def_leader_fell := random() < fall_p;
        if def_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = def_leader.owner and ordinal = def_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal)
            || ') caiu defendendo a aldeia — morte permanente, o nome entra para a linhagem.';
        else
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal) || ') defendeu a aldeia, sobreviveu e ganhou '
            || def_xp_gain || ' XP.';
        end if;
      end if;
      loot := array[0,0,0]::numeric[];
      if win then
        total := greatest(1, (tv.data->'res'->>0)::numeric + (tv.data->'res'->>1)::numeric + (tv.data->'res'->>2)::numeric);
        for i in 1..3 loop
          loot[i] := least((tv.data->'res'->>(i-1))::numeric,
                            floor(loot_cap * (tv.data->'res'->>(i-1))::numeric / total));
        end loop;
        tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
          (tv.data->'res'->>0)::numeric - loot[1],
          (tv.data->'res'->>1)::numeric - loot[2],
          (tv.data->'res'->>2)::numeric - loot[3]]));
      end if;
      -- Sannin: Jonin veterano, 2% por batalha vencida c/ perdas inimigas >=10, cap 3/aldeia
      sannin_note := '';
      if win and coalesce((survivors->>'jonin')::int,0) > 0
         and own_total + support_total >= 10
         and coalesce((fv.data->'troops'->>'sannin')::int,0)
             + coalesce((survivors->>'sannin')::int,0) < 3
         and random() < 0.02 then
        survivors := jsonb_set(survivors, '{jonin}', to_jsonb((survivors->>'jonin')::int - 1));
        survivors := jsonb_set(survivors, '{sannin}',
          to_jsonb(coalesce((survivors->>'sannin')::int,0) + 1));
        sannin_note := ' Um Jonin veterano se tornou SANNIN!';
      end if;
      support_note := case
        when support_total > 0 then ' Reforço de aldeias abandonadas vizinhas: '
          || support_total || ' Genin de ' || support_homes || ' aldeia(s); '
          || support_survivors || ' sobreviveu(ram) e voltou(ram) para casa.'
        when tv.owner is null and own_total = 0 then
          ' Sem tropa própria e sem apoio de vizinha: só a muralha/base defendeu.'
        else '' end;
      select name into atk_owner_name from private.players where user_id = m.owner;
      select name into def_owner_name from private.players where user_id = tv.owner;
      battle := jsonb_build_object(
        'v', 1,
        'seed', ((m.id * 1103515245 + m.arrive_ms / 1000) % 2147483647)::bigint,
        'march_id', m.id, 'at_ms', m.arrive_ms, 'win', win,
        'wall', (tv.data->'b'->>'wall')::int,
        'luck', round(luck_f, 3), 'morale', round(morale_f, 3),
        'loot', to_jsonb(loot),
        'attacker', jsonb_build_object(
          'village', fv.name, 'x', fv.x, 'y', fv.y, 'owner', atk_owner_name,
          'troops', troops, 'survivors', survivors,
          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(survivors))),
        'defender', jsonb_build_object(
          'village', tv.name, 'x', tv.x, 'y', tv.y, 'owner', def_owner_name,
          'troops', def_troops_before, 'survivors', tv.data->'troops',
          'support_genin', support_total, 'support_homes', support_homes,
          'support_survivors', support_survivors,
          'total', own_total + support_total,
          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'))
            + support_survivors),
        'leader', jsonb_build_object(
          'attacker', case when atk_leader.owner is null then null else jsonb_build_object(
            'name', atk_leader.name, 'title', private.leader_title(atk_leader.ordinal),
            'ordinal', atk_leader.ordinal, 'element', atk_leader.element,
            'specialty', atk_leader.specialty, 'relic', atk_leader.relic,
            'level', atk_leader.level, 'xp_gain', atk_xp_gain,
            'fell', atk_leader_fell) end,
          'defender', case when def_leader.owner is null then null else jsonb_build_object(
            'name', def_leader.name, 'title', private.leader_title(def_leader.ordinal),
            'ordinal', def_leader.ordinal, 'element', def_leader.element,
            'specialty', def_leader.specialty, 'relic', def_leader.relic,
            'level', def_leader.level, 'xp_gain', def_xp_gain,
            'fell', def_leader_fell) end));
      perform private.report(m.owner, case when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || sannin_note || leader_note,
        battle || jsonb_build_object('viewer_side', 'attacker'));
      if tv.owner is not null and tv.owner <> m.owner then
        perform private.report(tv.owner, case when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || ' (' || tv.x || '|' || tv.y || '). Saque: ' ||
          loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || leader_note,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      if def_leader.owner is not null
         and def_leader.owner is distinct from tv.owner
         and def_leader.owner is distinct from m.owner then
        perform private.report(def_leader.owner,
          case when def_leader_fell then 'HOKAGE caiu' else 'HOKAGE defendeu aldeia aliada' end,
          'Seu HOKAGE ' || def_leader.name || ' ('
          || private.leader_title(def_leader.ordinal) || ') '
          || case when def_leader_fell
               then 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || ') — morte permanente. Um sucessor pode ser criado na Torre do Hokage.'
               else 'defendeu ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || '), sobreviveu e ganhou ' || def_xp_gain || ' XP.' end,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      dist := sqrt(power(tv.x - fv.x, 2) + power(tv.y - fv.y, 2));
      select max((private.units()->key->>'spd')::numeric) into spd
        from jsonb_object_keys(troops) as key where (troops->>key)::int > 0;
      -- volta mesmo se as tropas zerarem, desde que o HOKAGE sobreviva
      if atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0) then
        insert into private.marches(owner, from_v, to_v, kind, troops, loot, depart_ms, arrive_ms, meta)
        values (m.owner, m.to_v, m.from_v, 'return',
          coalesce((select jsonb_object_agg(key, value::int)
                      from jsonb_each_text(survivors) where value::int > 0), '{}'::jsonb),
          to_jsonb(loot), private.now_ms(),
          private.now_ms() + (dist * coalesce(spd,10) * 60000 / speed)::bigint,
          case when atk_leader_back then jsonb_build_object('leader', true)
               else '{}'::jsonb end);
      end if;
    end if;
    update private.villages set data = fv.data where id = fv.id;
    update private.villages set data = tv.data where id = tv.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.process_due_events() from public, anon, authenticated;

-- ===== get_state (base 009 + leader/linhagem/meta) =====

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
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
end $$;

-- ===== map_around (base 009; monument entra em pontos/níveis) =====

create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb; revealed jsonb; posts jsonb;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as levels,
        coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
                    from jsonb_array_elements(
                      coalesce(v.data->'stationed_support','[]'::jsonb)) s),0)::int
          as stationed_support_genin
        into r
        from private.villages v left join private.players p on p.user_id = v.owner
       where v.x = xx and v.y = yy;
      if found then out := out || jsonb_build_array(to_jsonb(r));
      elsif private.seeded_abandoned(xx,yy) then
        out := out || jsonb_build_array(jsonb_build_object(
          'x',xx,'y',yy,'name','Aldeia abandonada','owner',null,
          'points', 30 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2)*5,
          'levels', 6 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2), 'stationed_support_genin', 0));
      end if;
    end loop;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object(
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'genin', coalesce((m.troops->>'genin')::int,0),
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms)
    order by m.arrive_ms), '[]'::jsonb)
  into marches
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  where not m.done and (m.meta->>'abandoned_support')::boolean
    and tv.x between p_x-7 and p_x+7 and tv.y between p_y-5 and p_y+5;
  select coalesce(jsonb_agg(jsonb_build_object(
      'from_x', fv.x, 'from_y', fv.y, 'to_x', tv.x, 'to_y', tv.y,
      'kind', m.kind, 'troops', m.troops,
      'depart_ms', m.depart_ms, 'arrive_ms', m.arrive_ms) order by m.arrive_ms), '[]'::jsonb)
  into revealed
  from private.marches m
  join private.villages fv on fv.id = m.from_v
  join private.villages tv on tv.id = m.to_v
  where not m.done and m.owner is distinct from auth.uid()
    and exists (select 1 from private.anbu_posts ap
      where ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
        or ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5);
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

revoke all on function public.get_state(), public.map_around(int,int) from public, anon;
grant execute on function public.get_state(), public.map_around(int,int) to authenticated;
