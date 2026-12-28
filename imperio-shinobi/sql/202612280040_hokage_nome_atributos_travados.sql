-- Império Shinobi — migration 040: nome e atributos do Hokage travados.
-- João 2026-12-28: nome NÃO muda depois de criar; atributo já adicionado
-- NÃO reduz (só aumenta com pontos livres de nível). Mantém as travas da
-- 038 (elemento/especialidade/aparência). Relíquia segue sintonização
-- 2h/recarga 24h. Idempotente; aplicar depois da 039. Backup antes (pai).
--
-- Overload antiga (pré-033, 6 args, sem p_appearance) pode ter restado no
-- banco vivo da restauração divergente: ela NÃO tem trava nenhuma e uma
-- chamada RPC sem p_appearance cairia nela, furando 038/040. Derruba aqui;
-- a assinatura atual (7 args, p_appearance default null) atende também
-- chamadas de 6 args, já com as travas.
drop function if exists public.leader_configure(bigint,text,text,text,jsonb,text);

-- Maior valor por atributo entre dois conjuntos (pending antigo nunca reduz).
create or replace function private.leader_attrs_max(p_a jsonb, p_b jsonb)
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'forca', greatest(coalesce((p_a->>'forca')::int,0),
                      coalesce((p_b->>'forca')::int,0)),
    'chakra', greatest(coalesce((p_a->>'chakra')::int,0),
                       coalesce((p_b->>'chakra')::int,0)),
    'estrategia', greatest(coalesce((p_a->>'estrategia')::int,0),
                           coalesce((p_b->>'estrategia')::int,0)),
    'velocidade', greatest(coalesce((p_a->>'velocidade')::int,0),
                           coalesce((p_b->>'velocidade')::int,0))) $$;
revoke all on function private.leader_attrs_max(jsonb,jsonb)
  from public, anon, authenticated;

-- Sintonização pendente antiga não pode trocar identidade/nome nem reduzir
-- atributo ao concluir: normaliza pending p/ os valores atuais (atributos
-- pelo maior valor entre atual e pendente).
update private.leaders
   set pending = pending
     || jsonb_build_object('name', name, 'element', element,
                           'specialty', specialty, 'appearance', appearance,
                           'attrs', private.leader_attrs_max(
                             attrs, pending->'attrs'))
 where alive and pending is not null;

-- leader_tick: aplica pending SEM tocar nome/elemento/especialidade/
-- aparência e sem reduzir atributo.
create or replace function private.leader_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare l record;
begin
  update private.leaders set
    attrs = private.leader_attrs_max(attrs, pending->'attrs'),
    relic = pending->>'relic',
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

-- leader_configure (base 038): rejeita trocar nome/elemento/especialidade/
-- aparência e reduzir qualquer atributo; sintonização só p/ relíquia.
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
  if btrim(p_name) <> l.name then
    raise exception 'nome travado após criar o Hokage — só o sucessor, após a morte, escolhe outro'; end if;
  if p_element <> l.element then
    raise exception 'elemento travado após criar o Hokage — só o sucessor, após a morte, escolhe outro'; end if;
  if p_specialty <> l.specialty then
    raise exception 'especialidade travada após criar o Hokage — só o sucessor, após a morte, escolhe outra'; end if;
  if private.leader_appearance_norm(coalesce(p_appearance, l.appearance))
       <> private.leader_appearance_norm(l.appearance) then
    raise exception 'aparência travada após criar o Hokage — só o sucessor, após a morte, escolhe outro preset'; end if;
  if l.status <> 'home' or l.at_v is distinct from p_village then
    raise exception 'HOKAGE precisa estar em casa nesta aldeia para configurar'; end if;
  select * into v from private.villages where id = p_village and owner = uid;
  if not found then raise exception 'aldeia inválida'; end if;
  if not private.leader_attrs_ok(p_attrs, 3 * l.level) then
    raise exception 'atributos inválidos: soma máxima %, cada um 0 a 12', 3 * l.level; end if;
  if exists (select 1 from unnest(array['forca','chakra','estrategia',
        'velocidade']) k
      where coalesce((private.leader_attrs_norm(p_attrs)->>k)::int,0)
          < coalesce((private.leader_attrs_norm(l.attrs)->>k)::int,0)) then
    raise exception 'atributo não pode reduzir depois de adicionado — só aumentar com pontos livres'; end if;
  identity_change := p_relic <> l.relic;
  if not identity_change then
    update private.leaders set name = l.name,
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
    pending = jsonb_build_object('name', l.name, 'element', l.element,
      'specialty', l.specialty, 'attrs', private.leader_attrs_norm(p_attrs),
      'relic', p_relic,
      'appearance', private.leader_appearance_norm(l.appearance))
   where owner = uid and ordinal = l.ordinal returning * into l;
  return jsonb_build_object('ok', true, 'attuning', true,
    'attune_until', l.attune_until, 'cooldown_until', l.cooldown_until,
    'leader', private.leader_json(l));
end $$;
revoke all on function public.leader_configure(bigint,text,text,text,jsonb,text,jsonb)
  from public, anon;
grant execute on function public.leader_configure(bigint,text,text,text,jsonb,text,jsonb)
  to authenticated;
