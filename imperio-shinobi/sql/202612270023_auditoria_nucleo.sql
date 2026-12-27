-- Império Shinobi — migração 023: núcleo da auditoria 2026-12-27
-- Itens 1, 4, 5 e 6 da prioridade máxima (servidor):
--  1) public.report_mark_read(p_id) — o cliente chama {p_id: r.id}
--     (online/index.html, openBattle); a assinatura casa com ISSO, não
--     com p_report. p_id null = marcar todos os próprios (mesmo padrão
--     de notif_mark_read; o cliente atual não usa, mas relatório sem
--     batalha só zera o badge com essa chamada — fica pronta).
--     Dono apenas (account = auth.uid()), idempotente, devolve unread.
--  4) Elemento POR TROPA ligado no process: substitui o `elem_f := 1`
--     da 020 (corpo vivo compacto) e o element_factor de aldeia da
--     013/015 (corpo local) por fator ponderado atk×def da composição
--     atacante (troops da marcha) contra a defensora (tv.data.troops +
--     apoio estacionado de jogador: stationed_before no local,
--     st_before no compacto pós-019; apoio de abandonada é só Genin,
--     neutro, não entra). Genin/ANBU/Emissário/legadas = neutros
--     (SEM fallback de aldeia — elemento de aldeia foi removido na
--     020); Sannin (todos) = neutro no par. Ciclo fogo>vento>raio>
--     terra>água>fogo, ±5% ponderado. battle.element.factor passa a
--     ser esse fator; attacker/defender viram o elemento dominante
--     da composição ('neutro' se nenhum ninja elemental).
--  5) Sino de aldeia vazia: private.report_notify(..., p_notify)
--     grava o relatório sempre e só notifica se p_notify; o process
--     passa notify = (defensor total > 0) nos relatórios de batalha
--     do atacante e do dono defensor. Relatório continua existindo;
--     o badge do cliente já filtra defensor 0.
--  6) map_around: 'hospital' entra nas listas de pontos/níveis
--     (017:291-298), igual a village_points (018) e ao cliente.
-- Patches guardados e idempotentes; âncora obrigatória que não casa
-- => EXCEÇÃO nomeando a âncora e nada daquele bloco é aplicado
-- (falha fechado; o pai adapta lendo o corpo vivo, nunca de memória).
-- NÃO aplicar sem backup + blocos exatos do README-023-027.

-- ===== 1) report_mark_read =====
create or replace function public.report_mark_read(p_id bigint default null)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); n int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  update private.reports set read = true
   where account = uid and not read and (p_id is null or id = p_id);
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'marked', n,
    'unread', (select count(*) from private.reports
                where account = uid and not read
                  and not (battle is not null
                    and coalesce((battle->'defender'->>'total')::int,0) = 0)));
end $$;
revoke all on function public.report_mark_read(bigint) from public, anon;
grant execute on function public.report_mark_read(bigint) to authenticated;

-- ===== 4) fator elemental por tropa (sem fallback de aldeia) =====
-- Média ponderada atk×def de element_factor por par de tropas.
-- Tropa sem elemento próprio (genin/anbu/emissario/legada) e Sannin
-- ('todos') são neutros no par (fator 1), mas o peso deles dilui a
-- vantagem: metade Genin + metade fogo contra vento = 1,025.
-- Um dos lados vazio/sem peso => 1 (aldeia vazia não tem elemento).
create or replace function private.troops_element_factor(
  atk_troops jsonb, def_troops jsonb)
returns numeric language sql immutable as $$
  with a as (
    select private.troop_element(e.key) as elem,
           coalesce((private.units()->e.key->>'atk')::numeric,0)
             * greatest(0, e.value::numeric) as w
      from jsonb_each_text(coalesce(atk_troops,'{}'::jsonb)) e
     where e.value ~ '^-?[0-9]+(\.[0-9]+)?$'),
  d as (
    select private.troop_element(e.key) as elem,
           coalesce((private.units()->e.key->>'def')::numeric,10)
             * greatest(0, e.value::numeric) as w
      from jsonb_each_text(coalesce(def_troops,'{}'::jsonb)) e
     where e.value ~ '^-?[0-9]+(\.[0-9]+)?$')
  select case
    when (select coalesce(sum(w),0) from a) <= 0
      or (select coalesce(sum(w),0) from d) <= 0 then 1.0
    else (select sum(a.w * d.w * case
              when a.elem is null or d.elem is null
                or a.elem = 'todos' or d.elem = 'todos' then 1.0
              else private.element_factor(a.elem, d.elem) end)
            / ((select sum(w) from a) * (select sum(w) from d))
            from a cross join d)
    end $$;
-- Assinatura antiga da 016 (com fallback de aldeia): mantida por
-- compatibilidade, mas os fallbacks agora são IGNORADOS — elemento
-- de aldeia não existe mais (020). Quem chamar recebe o fator novo.
create or replace function private.troops_element_factor(
  atk_troops jsonb, def_troops jsonb, atk_fallback text, def_fallback text)
returns numeric language sql immutable as $$
  select private.troops_element_factor(atk_troops, def_troops) $$;
-- elemento dominante da composição (p/ battle.element e combat_note)
create or replace function private.dominant_element(t jsonb, p_side text)
returns text language sql immutable as $$
  select coalesce((select private.troop_element(e.key) as elem
      from jsonb_each_text(coalesce(t,'{}'::jsonb)) e
     where e.value ~ '^-?[0-9]+(\.[0-9]+)?$'
       and private.troop_element(e.key) in
           ('fogo','agua','terra','raio','vento')
     group by private.troop_element(e.key)
     order by sum(coalesce((private.units()->e.key->
                 case when p_side = 'def' then 'def' else 'atk' end
               )::numeric,0) * greatest(0, e.value::numeric)) desc
     limit 1), 'neutro') $$;
-- soma duas composições {chave:n} (defensor = casa + estacionado)
create or replace function private.merge_troops(a jsonb, b jsonb)
returns jsonb language sql immutable as $$
  select coalesce((select jsonb_object_agg(key, tot)
    from (select e.key, sum(e.value::int) as tot
            from (select coalesce(a,'{}'::jsonb) as t
                  union all select coalesce(b,'{}'::jsonb)) u,
                 jsonb_each_text(u.t) e
           where e.value ~ '^-?[0-9]+$'
           group by e.key) s), '{}'::jsonb) $$;
revoke all on function private.troops_element_factor(jsonb,jsonb),
  private.troops_element_factor(jsonb,jsonb,text,text),
  private.dominant_element(jsonb,text), private.merge_troops(jsonb,jsonb)
  from public, anon, authenticated;

-- ===== 5) relatório com sino opcional =====
-- Núcleo único: grava sempre; notifica só se p_notify. As assinaturas
-- antigas private.report(3/4 args) viram wrappers com notify=true,
-- então nenhum chamador existente muda de comportamento.
create or replace function private.report_notify(
  acc uuid, title text, body text, battle jsonb, p_notify boolean)
returns void language plpgsql security definer
set search_path = private, public as $$
begin
  if acc is null then return; end if;
  insert into private.reports(account, at_ms, title, body, battle)
    values (acc, private.now_ms(), title, body, battle);
  if coalesce(p_notify, true) then
    perform private.notify(acc,
      case when title ilike '%conquistada%' or title ilike '%conquista%' then 'conquest'
           when title ilike '%lealdade caiu%' then 'loyalty'
           when title ilike '%vitória%' or title ilike '%defesa venceu%' then 'battle_win'
           when title ilike '%derrota%' or title ilike '%atacada%' then 'battle_loss'
           when title ilike '%apoio%' then 'support'
           when title ilike '%espi%' or title ilike '%anbu%' then 'spy'
           when title ilike '%hokage%' then 'leader'
           else 'report' end,
      title, body);
  end if;
end $$;
create or replace function private.report(acc uuid, title text, body text)
returns void language sql security definer
set search_path = private, public as $$
  select private.report_notify(acc, title, body, null, true) $$;
create or replace function private.report(
  acc uuid, title text, body text, battle jsonb)
returns void language sql security definer
set search_path = private, public as $$
  select private.report_notify(acc, title, body, battle, true) $$;
revoke all on function private.report_notify(uuid,text,text,jsonb,boolean),
  private.report(uuid,text,text), private.report(uuid,text,text,jsonb)
  from public, anon, authenticated;

-- ===== patches no process_due_events (elemento + sino) =====
do $$
declare def text; a text; r text; compact boolean;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then
    raise exception '023 anchor process: private.process_due_events não existe';
  end if;
  if position('troops_element_factor(troops' in def) > 0
     and position('report_notify(m.owner' in def) > 0 then
    raise notice '023: process já patchado (elemento+sino)';
    return;
  end if;
  compact := position('pstationed_total' in def) = 0;
  if compact and position('st_before' in def) = 0 then
    raise exception '023 anchor elem-stationed-compact: st_before (019) ausente no process';
  end if;
  if not compact and position('stationed_before' in def) = 0 then
    raise exception '023 anchor elem-stationed-local: stationed_before ausente no process';
  end if;

  -- (4) elemento por tropa. Âncoras: compacta pós-020 e local 015.
  if compact then
    a := 'elem_f := 1; -- 020 sem elemento de aldeia';
    if position(a in def) = 0 then
      -- variante sem o comentário da 020
      a := 'elem_f := 1;';
    end if;
    if position(a in def) = 0 then
      raise exception '023 anchor elem-compact: %', 'elem_f := 1;';
    end if;
    r := 'atk_elem := private.dominant_element(troops, ''atk''); '
      || 'def_elem := private.dominant_element('
      || 'private.merge_troops(tv.data->''troops'', '
      || 'coalesce(st_before,''{}''::jsonb)), ''def''); '
      || 'elem_f := private.troops_element_factor(troops, '
      || 'private.merge_troops(tv.data->''troops'', '
      || 'coalesce(st_before,''{}''::jsonb))); -- 023 elemento por tropa';
    def := replace(def, a, r);
    -- o bloco antigo do Sannin (se sobrou no compacto) sai: o fator
    -- novo já trata Sannin como neutro no par
    def := replace(def,
      'if elem_f < 1 and coalesce((troops->>''sannin'')::int,0) > 0 then elem_f := 1; end if;',
      '');
  else
    -- local pós-020 (sequência 001->022) e local pré-020 (013/015)
    a := $x$      atk_elem := private.village_element(fv.data, fv.x, fv.y);
      def_elem := private.village_element(tv.data, tv.x, tv.y);
      elem_f := 1; -- 020 sem elemento de aldeia
      if elem_f < 1 and coalesce((troops->>'sannin')::int,0) > 0 then
        elem_f := 1; -- Sannin tem todos os elementos: ignora desvantagem
      end if;$x$;
    if position(a in def) = 0 then
      a := $x$      atk_elem := private.village_element(fv.data, fv.x, fv.y);
      def_elem := private.village_element(tv.data, tv.x, tv.y);
      elem_f := private.element_factor(atk_elem, def_elem);
      if elem_f < 1 and coalesce((troops->>'sannin')::int,0) > 0 then
        elem_f := 1; -- Sannin tem todos os elementos: ignora desvantagem
      end if;$x$;
    end if;
    if position(a in def) = 0 then
      raise exception '023 anchor elem-local: %',
        'elem_f := 1; -- 020 / elem_f := private.element_factor(atk_elem, def_elem);';
    end if;
    r := $x$      -- 023: elemento POR TROPA (Genin/ANBU/legada neutros,
      -- Sannin neutro no par; defensor = casa + estacionado)
      atk_elem := private.dominant_element(troops, 'atk');
      def_elem := private.dominant_element(
        private.merge_troops(tv.data->'troops', stationed_before), 'def');
      elem_f := private.troops_element_factor(troops,
        private.merge_troops(tv.data->'troops', stationed_before));$x$;
    def := replace(def, a, r);
  end if;

  -- (5) sino só com defensor > 0 nos relatórios de batalha.
  -- Âncora curta e estável: a chamada com o título da batalha.
  -- report(...) vira report_notify(..., <defensor total> > 0):
  -- o último argumento (battle || viewer_side) ganha o p_notify.
  if compact then
    a := 'battle || jsonb_build_object(''viewer_side'', ''attacker''))';
    if position(a in def) = 0 then
      raise exception '023 anchor bell-atk-compact: %', a;
    end if;
    def := replace(def, a,
      'battle || jsonb_build_object(''viewer_side'', ''attacker''), '
      || '(own_total + support_total + coalesce(st_total,0)) > 0)');
    a := 'perform private.report(m.owner, case when conquered';
    if position(a in def) = 0 then
      raise exception '023 anchor bell-atk-call-compact: %', a;
    end if;
    def := replace(def, a,
      'perform private.report_notify(m.owner, case when conquered');
    a := 'battle || jsonb_build_object(''viewer_side'', ''defender''))';
    if position(a in def) > 0 then
      -- defensor dono: mesma regra (aldeia vazia não toca sino).
      -- replace() troca TODAS: a do Hokage defensor também viraria
      -- quiet com defensor 0 — aceitável? Não: Hokage presente é
      -- batalha de verdade. Por isso só a PRIMEIRA ocorrência,
      -- via position/substring.
      def := substring(def from 1 for position(a in def) - 1)
        || 'battle || jsonb_build_object(''viewer_side'', ''defender''), '
        || '(own_total + support_total + coalesce(st_total,0)) > 0)'
        || substring(def from position(a in def) + length(a));
      a := 'perform private.report(old_owner, case when conquered';
      if position(a in def) > 0 then
        def := replace(def, a,
          'perform private.report_notify(old_owner, case when conquered');
      end if;
    end if;
  else
    a := $x$battle || jsonb_build_object('viewer_side', 'attacker'))$x$;
    if position(a in def) = 0 then
      raise exception '023 anchor bell-atk-local: %', a;
    end if;
    def := replace(def, a,
      $x$battle || jsonb_build_object('viewer_side', 'attacker'),
        (own_total + support_total + pstationed_total) > 0)$x$);
    a := '      perform private.report(m.owner,';
    if position(a in def) = 0 then
      raise exception '023 anchor bell-atk-call-local: %', a;
    end if;
    def := replace(def, a, '      perform private.report_notify(m.owner,');
    a := $x$battle || jsonb_build_object('viewer_side', 'defender'))$x$;
    if position(a in def) = 0 then
      raise exception '023 anchor bell-def-local: %', a;
    end if;
    -- só a primeira (dono defensor); a do Hokage defensor mantém sino
    def := substring(def from 1 for position(a in def) - 1)
      || $x$battle || jsonb_build_object('viewer_side', 'defender'),
          (own_total + support_total + pstationed_total) > 0)$x$
      || substring(def from position(a in def) + length(a));
    a := '        perform private.report(old_owner,';
    if position(a in def) = 0 then
      raise exception '023 anchor bell-def-call-local: %', a;
    end if;
    def := replace(def, a, '        perform private.report_notify(old_owner,');
  end if;

  execute def;
  raise notice '023: process patchado (compacto=%)', compact;
end $$;

-- ===== 6) map_around: hospital nos pontos/níveis =====
do $$
declare def text; a text; n int;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'map_around';
  if def is null then
    raise exception '023 anchor map: public.map_around não existe';
  end if;
  if position('''hospital''' in def) > 0 then
    raise notice '023: map_around já inclui hospital';
    return;
  end if;
  a := '''main'',''barracks'',''wood'',''clay'',''iron'',''farm'',''warehouse'',''wall'',''monument'',''academia'',''hideout'',''market''';
  n := (length(def) - length(replace(def, a, ''))) / length(a);
  if n = 0 then
    raise exception '023 anchor map-buildings: lista de prédios sem hospital não encontrada';
  end if;
  def := replace(def, a, a || ',''hospital''');
  execute def;
  raise notice '023: map_around hospital em % lista(s)', n;
end $$;
