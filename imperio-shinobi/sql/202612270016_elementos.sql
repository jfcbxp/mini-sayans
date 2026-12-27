-- Império Shinobi — migração 016: ELEMENTO DO CHUNIN / HERANÇA NO JONIN
-- Decisão (2026-12-27): o elemento nasce na promoção a Chunin e é
-- herdado pelo Jonin junto da especialidade.
--
-- Chaves novas de tropa (mesmos stats/custos/tempos de antes):
--   chunin_fogo|agua|terra|raio|vento          (from genin, front tai)
--   jonin_tai|nin|gen_<elemento>  (15 chaves; from chunin_<elemento>)
-- Chaves legadas chunin / jonin_tai / jonin_nin / jonin_gen / jonin
-- CONTINUAM em private.units() com "legacy":true (relatórios antigos e
-- qualquer resíduo renderizam/calculam), mas a migração de dados abaixo
-- converte as tropas existentes p/ as chaves novas usando o elemento da
-- aldeia (data.element; abandonada/sem elemento = hash das coords, via
-- private.village_element). Relatórios históricos NÃO são convertidos.
--
-- promote(p_village, p_from, p_qty, p_spec) — mesma assinatura:
--   genin          -> chunin_<elemento>   (p_spec = ELEMENTO escolhido)
--   chunin_<elem>  -> jonin_<spec>_<elem> (p_spec = especialidade; o
--                                          elemento é HERDADO do Chunin)
--   chunin (legado)-> jonin_<spec>_<elemento da aldeia>
--   jonin_* (qualquer, incl. legado) -> anbu
-- Sacrifício 1-pra-1, req, população, custo e trainQ: iguais à 013.
--
-- Batalha: process_due_events NÃO é substituída aqui (a versão ao vivo
-- diverge da 015). Tudo nela que é genérico já funciona com as chaves
-- novas: frentes via private.unit_front (atualizada abaixo p/ casar
-- jonin_nin_%/jonin_gen_%), def_factor já casava 'jonin%', e
-- atk/def/spd/loot/pop vêm de private.units() por chave. march/train/
-- pop_used/get_state idem (get_state já devolve 'units', private.units(),
-- então o cliente recebe as chaves novas sem mudar o RPC).
-- Elemento POR TROPA no cálculo (±5% ponderado) fica pronto no helper
-- private.troops_element_factor(), mas ligá-lo exige patch no corpo vivo
-- do process — patch OPCIONAL entregue à parte, fora desta migration.
-- Idem o sannin_from hardcoded (jonin_tai/nin/gen/jonin): sem o patch,
-- Jonin de chave nova não vira Sannin (nada quebra; só não acontece).
--
-- Idempotente: rodar de novo não duplica nem perde tropa (conversão só
-- mexe em chave legada; colisão soma). NÃO executar sem o fluxo
-- combinado: blocos exatos + inventário + teste API + teste no jogo.

-- ===== units: chaves novas + legadas marcadas =====
create or replace function private.units() returns jsonb language sql immutable as $$
  select '{
           "genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1},"front":"tai"},
           "chunin_fogo":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"fogo"},
           "chunin_agua":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"agua"},
           "chunin_terra":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"terra"},
           "chunin_raio":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"raio"},
           "chunin_vento":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"vento"},
           "chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","legacy":true},
           "jonin_tai_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"tai","spec":"taijutsu","elem":"fogo"},
           "jonin_tai_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"tai","spec":"taijutsu","elem":"agua"},
           "jonin_tai_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"tai","spec":"taijutsu","elem":"terra"},
           "jonin_tai_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"tai","spec":"taijutsu","elem":"raio"},
           "jonin_tai_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"tai","spec":"taijutsu","elem":"vento"},
           "jonin_nin_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"nin","spec":"ninjutsu","elem":"fogo"},
           "jonin_nin_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"nin","spec":"ninjutsu","elem":"agua"},
           "jonin_nin_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"nin","spec":"ninjutsu","elem":"terra"},
           "jonin_nin_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"nin","spec":"ninjutsu","elem":"raio"},
           "jonin_nin_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"nin","spec":"ninjutsu","elem":"vento"},
           "jonin_gen_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"gen","spec":"genjutsu","elem":"fogo"},
           "jonin_gen_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"gen","spec":"genjutsu","elem":"agua"},
           "jonin_gen_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"gen","spec":"genjutsu","elem":"terra"},
           "jonin_gen_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"gen","spec":"genjutsu","elem":"raio"},
           "jonin_gen_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"gen","spec":"genjutsu","elem":"vento"},
           "jonin_tai":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"tai","spec":"taijutsu","legacy":true},
           "jonin_nin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"nin","spec":"ninjutsu","legacy":true},
           "jonin_gen":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"gen","spec":"genjutsu","legacy":true},
           "jonin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"tai","legacy":true},
           "anbu":{"atk":40,"def":40,"spd":9,"loot":0,"pop":2,"cost":[400,300,400],"t":60,"from_any":["jonin_tai_fogo","jonin_tai_agua","jonin_tai_terra","jonin_tai_raio","jonin_tai_vento","jonin_nin_fogo","jonin_nin_agua","jonin_nin_terra","jonin_nin_raio","jonin_nin_vento","jonin_gen_fogo","jonin_gen_agua","jonin_gen_terra","jonin_gen_raio","jonin_gen_vento","jonin_tai","jonin_nin","jonin_gen","jonin"]},
           "sannin":{"atk":600,"def":400,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0,"front":"all","elem":"todos"},
           "emissario":{"atk":30,"def":100,"spd":35,"loot":0,"pop":100,"cost":[20000,25000,20000],"t":180,"req":{"academia":1},"front":"all"}}'::jsonb $$;

-- ===== frente/defesa: casar jonin_nin_<elem> e jonin_gen_<elem> =====
-- (def_factor já usava k like 'jonin%'; recriada igual por segurança)
create or replace function private.unit_front(k text) returns int
language sql immutable as $$ select case
  when k like 'jonin\_nin%' then 2
  when k like 'jonin\_gen%' then 3
  when k in ('sannin','emissario','anbu') then 0
  else 1 end $$;
create or replace function private.def_factor(k text, f int) returns numeric
language sql immutable as $$ select case
  when k = 'sannin' or k = 'emissario' then 1.0
  when k = 'anbu' then 0.4
  when private.unit_front(k) = f then 1.0
  when k like 'jonin%' then 0.4
  else 0.3 end $$;

-- ===== elemento de uma chave de tropa =====
-- chunin_<elem> / jonin_<spec>_<elem> -> <elem>; sannin -> 'todos';
-- genin/anbu/emissario e legadas -> null (usam o elemento da aldeia).
create or replace function private.troop_element(k text) returns text
language sql immutable as $$ select case
  when k ~ '^chunin_(fogo|agua|terra|raio|vento)$' then split_part(k,'_',2)
  when k ~ '^jonin_(tai|nin|gen)_(fogo|agua|terra|raio|vento)$'
    then split_part(k,'_',3)
  when k = 'sannin' then 'todos'
  else null end $$;

-- ===== fator elemental ponderado por tropa (p/ o patch opcional) =====
-- Média ponderada (atk do atacante × def do defensor) de
-- element_factor(elem_atk, elem_def) par a par. Tropa sem elemento
-- próprio (genin, legada) usa o elemento da aldeia (fallback); Sannin
-- ('todos') é neutro: não ganha nem perde vantagem. Sem tropa de um
-- lado, cai no fator aldeia×aldeia de antes.
create or replace function private.troops_element_factor(
  atk_troops jsonb, def_troops jsonb, atk_fallback text, def_fallback text)
returns numeric language sql immutable as $$
  with a as (
    select coalesce(private.troop_element(e.key), atk_fallback) as elem,
           coalesce((private.units()->e.key->>'atk')::numeric,0)
             * greatest(0, e.value::numeric) as w
      from jsonb_each_text(coalesce(atk_troops,'{}'::jsonb)) e
     where e.value ~ '^-?[0-9]+(\.[0-9]+)?$'),
  d as (
    select coalesce(private.troop_element(e.key), def_fallback) as elem,
           coalesce((private.units()->e.key->>'def')::numeric,10)
             * greatest(0, e.value::numeric) as w
      from jsonb_each_text(coalesce(def_troops,'{}'::jsonb)) e
     where e.value ~ '^-?[0-9]+(\.[0-9]+)?$')
  select case
    when (select coalesce(sum(w),0) from a) <= 0
      or (select coalesce(sum(w),0) from d) <= 0
    then private.element_factor(atk_fallback, def_fallback)
    else (select sum(a.w * d.w * case
              when a.elem = 'todos' or d.elem = 'todos' then 1.0
              else private.element_factor(a.elem, d.elem) end)
            / ((select sum(w) from a) * (select sum(w) from d))
            from a cross join d)
    end $$;
revoke all on function private.unit_front(text), private.def_factor(text,int),
  private.troop_element(text),
  private.troops_element_factor(jsonb,jsonb,text,text)
  from public, anon, authenticated;

-- ===== conversão de chaves legadas (helpers da migração de dados) =====
-- chunin -> chunin_<elem>; jonin_tai|nin|gen -> jonin_<spec>_<elem>;
-- jonin (pré-013, era taijutsu) -> jonin_tai_<elem>. Colisão soma.
create or replace function private.legacy_troop_key(k text, elem text)
returns text language sql immutable as $$ select case k
  when 'chunin' then 'chunin_' || elem
  when 'jonin_tai' then 'jonin_tai_' || elem
  when 'jonin_nin' then 'jonin_nin_' || elem
  when 'jonin_gen' then 'jonin_gen_' || elem
  when 'jonin' then 'jonin_tai_' || elem
  else k end $$;
create or replace function private.convert_legacy_troops(t jsonb, elem text)
returns jsonb language plpgsql immutable as $$
declare out jsonb := '{}'::jsonb; e record; nk text; n int;
begin
  for e in select key, value from jsonb_each_text(coalesce(t,'{}'::jsonb)) loop
    nk := private.legacy_troop_key(e.key,
            case when elem in ('fogo','agua','terra','raio','vento')
                 then elem else 'fogo' end);
    n := case when e.value ~ '^-?[0-9]+(\.[0-9]+)?$'
              then floor(e.value::numeric)::int else 0 end;
    out := jsonb_set(out, array[nk],
             to_jsonb(coalesce((out->>nk)::int,0) + n));
  end loop;
  return out;
end $$;
create or replace function private.convert_legacy_trainq(q jsonb, elem text)
returns jsonb language sql immutable as $$
  select coalesce((select jsonb_agg(
      case when item->>'unit' in ('chunin','jonin_tai','jonin_nin','jonin_gen','jonin')
           then jsonb_set(item, '{unit}', to_jsonb(private.legacy_troop_key(
                  item->>'unit',
                  case when elem in ('fogo','agua','terra','raio','vento')
                       then elem else 'fogo' end)))
           else item end order by ord)
    from jsonb_array_elements(coalesce(q,'[]'::jsonb))
         with ordinality as x(item, ord)), '[]'::jsonb) $$;
revoke all on function private.legacy_troop_key(text,text),
  private.convert_legacy_troops(jsonb,text),
  private.convert_legacy_trainq(jsonb,text)
  from public, anon, authenticated;

-- ===== fresh_village: base 014, tropas já nas chaves novas =====
-- (só genin + chunin_<elem> zerados + anbu/sannin/emissario; chave
-- ausente = 0 em todos os loops genéricos e no cliente)
create or replace function private.fresh_village() returns jsonb language sql as $$
  select jsonb_build_object(
    'res', jsonb_build_array(800,800,800), 'updated', private.now_ms(),
    'b', '{"main":1,"barracks":0,"wood":1,"clay":1,"iron":1,"farm":1,"warehouse":1,"wall":0,"monument":0,"academia":0,"hideout":0,"market":0}'::jsonb,
    'troops', '{"genin":30,"chunin_fogo":0,"chunin_agua":0,"chunin_terra":0,"chunin_raio":0,"chunin_vento":0,"anbu":0,"sannin":0,"emissario":0}'::jsonb,
    'buildQ', '[]'::jsonb, 'trainQ', '[]'::jsonb, 'loyalty', 100, 'element', 'fogo') $$;

-- ===== ensure_abandoned: base 014, tropas nas chaves novas =====
create or replace function private.ensure_abandoned(px int, py int) returns bigint
language plpgsql as $$
declare vid bigint; d jsonb; h int; dist_p numeric; age_d numeric;
  genin_n int; wall_n int; tier int;
begin
  select id into vid from private.villages where x = px and y = py;
  if vid is not null or not private.seeded_abandoned(px, py) then return vid; end if;
  h := abs(hashtextextended(px::text || ':' || py::text, 7)) % 100;
  select min(sqrt(power(v.x-px,2)+power(v.y-py,2))) into dist_p
    from private.villages v where v.owner is not null;
  dist_p := coalesce(dist_p, 999);
  age_d := greatest(0, (private.now_ms() - 1798243200000) / 86400000.0);
  if dist_p <= 15 then tier := 0;
  elsif dist_p <= 30 then tier := 1;
  else tier := 2; end if;
  genin_n := case tier when 0 then h % 13
                       when 1 then 4 + (h % 21) + least(10, floor(age_d)::int)
                       else 10 + (h % 31) + least(20, floor(age_d)::int) end;
  wall_n := case tier when 0 then h % 2 when 1 then h % 3 else 1 + (h % 3) end;
  d := private.fresh_village();
  d := jsonb_set(d, '{res}', jsonb_build_array(800,800,800));
  d := jsonb_set(d, '{troops}', jsonb_build_object('genin', genin_n, 'chunin_fogo', 0, 'chunin_agua', 0, 'chunin_terra', 0, 'chunin_raio', 0, 'chunin_vento', 0, 'anbu', 0, 'sannin', 0, 'emissario', 0));
  d := jsonb_set(d, '{b}', case tier
    when 0 then jsonb_build_object('main',1,'barracks',0,'wood',1,'clay',1,'iron',1,
                  'farm',1,'warehouse',1,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0)
    when 1 then jsonb_build_object('main',3,'barracks',2,'wood',5,'clay',5,'iron',4,
                  'farm',3,'warehouse',4,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0)
    else jsonb_build_object('main',6,'barracks',4,'wood',9,'clay',9,'iron',8,
                  'farm',7,'warehouse',7,'wall',wall_n,'monument',0,'academia',0,'hideout',0,'market',0) end);
  d := d || jsonb_build_object('element', private.village_element('{}'::jsonb, px, py),
    'bonus', private.bonus_kind(px, py), 'abandoned', true, 'trainQ', '[]'::jsonb,
    'stationed_support', '[]'::jsonb, 'support_cooldown_until', 0);
  insert into private.villages(owner, name, x, y, data)
    values (null, 'Aldeia abandonada', px, py, d)
    on conflict (x, y) do nothing returning id into vid;
  if vid is null then select id into vid from private.villages where x = px and y = py; end if;
  return vid;
end $$;

-- ===== promote: elemento no Chunin, herança no Jonin =====
create or replace function public.promote(p_village bigint, p_from text, p_qty int,
  p_spec text default null)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target text; cfg jsonb; cost numeric[]; k text;
  spec text := lower(coalesce(p_spec,''));
  speed numeric := (select world_speed from private.game_config where id = 1);
begin
  perform private.process_due_events();
  select * into v from private.villages where id = p_village and owner = uid for update;
  if not found then raise exception 'aldeia inválida'; end if;
  v.data := private.tick_data(v.data);
  -- p_spec muda de sentido conforme a promoção (ver cabeçalho)
  if p_from = 'genin' then
    spec := replace(spec, 'á', 'a');  -- aceita "água"
    if spec not in ('fogo','agua','terra','raio','vento') then
      raise exception 'escolha o elemento do Chunin: fogo, agua, terra, raio ou vento';
    end if;
    target := 'chunin_' || spec;
  elsif p_from ~ '^chunin_(fogo|agua|terra|raio|vento)$' then
    target := case spec
      when 'taijutsu' then 'jonin_tai_' || split_part(p_from,'_',2)
      when 'tai' then 'jonin_tai_' || split_part(p_from,'_',2)
      when 'ninjutsu' then 'jonin_nin_' || split_part(p_from,'_',2)
      when 'nin' then 'jonin_nin_' || split_part(p_from,'_',2)
      when 'genjutsu' then 'jonin_gen_' || split_part(p_from,'_',2)
      when 'gen' then 'jonin_gen_' || split_part(p_from,'_',2)
      else null end;
    if target is null then
      raise exception 'escolha a especialidade do Jonin: taijutsu, ninjutsu ou genjutsu';
    end if;
  elsif p_from = 'chunin' then
    -- Chunin legado (sem elemento): herda o elemento da aldeia
    target := case spec
      when 'taijutsu' then 'jonin_tai' when 'tai' then 'jonin_tai'
      when 'ninjutsu' then 'jonin_nin' when 'nin' then 'jonin_nin'
      when 'genjutsu' then 'jonin_gen' when 'gen' then 'jonin_gen'
      else null end;
    if target is null then
      raise exception 'escolha a especialidade do Jonin: taijutsu, ninjutsu ou genjutsu';
    end if;
    target := target || '_' || private.village_element(v.data, v.x, v.y);
  elsif p_from ~ '^jonin(_(tai|nin|gen))?(_(fogo|agua|terra|raio|vento))?$' then
    target := 'anbu';
  else
    target := null;
  end if;
  if target is null or p_qty is null or p_qty <= 0 then
    raise exception 'promoção inválida'; end if;
  cfg := private.units()->target;
  if cfg is null then raise exception 'promoção inválida'; end if;
  for k in select jsonb_object_keys(coalesce(cfg->'req','{}'::jsonb)) loop
    if coalesce((v.data->'b'->>k)::int,0) < (cfg->'req'->>k)::int then
      raise exception 'requer % %', k, cfg->'req'->>k; end if;
  end loop;
  if coalesce((v.data->'troops'->>p_from)::int,0) < p_qty then
    raise exception 'ninjas insuficientes para sacrificar'; end if;
  if private.pop_used(v.id, v.data)
     + (coalesce((cfg->>'pop')::int,1) - coalesce((private.units()->p_from->>'pop')::int,1)) * p_qty
     > private.farm_cap(v.data)
  then raise exception 'população insuficiente — melhore a Fazenda'; end if;
  cost := array[(cfg->'cost'->>0)::numeric*p_qty,(cfg->'cost'->>1)::numeric*p_qty,
                (cfg->'cost'->>2)::numeric*p_qty];
  if (v.data->'res'->>0)::numeric < cost[1] or (v.data->'res'->>1)::numeric < cost[2]
     or (v.data->'res'->>2)::numeric < cost[3] then raise exception 'recursos insuficientes'; end if;
  v.data := jsonb_set(v.data, array['troops',p_from],
    to_jsonb((v.data->'troops'->>p_from)::int - p_qty));
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric-cost[1], (v.data->'res'->>1)::numeric-cost[2],
    (v.data->'res'->>2)::numeric-cost[3]]));
  v.data := jsonb_set(v.data, '{trainQ}', (v.data->'trainQ') || jsonb_build_array(
    jsonb_build_object('unit',target,'left',p_qty,
      'per',(cfg->>'t')::numeric*60/speed,
      'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint)));
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok',true,'target',target);
end $$;

-- ===== migração de dados: legado -> chave com elemento =====
-- Aldeias: tropas + fila de treino pelo elemento da própria aldeia.
update private.villages v set data = jsonb_set(
    jsonb_set(v.data, '{troops}',
      private.convert_legacy_troops(v.data->'troops',
        private.village_element(v.data, v.x, v.y))),
    '{trainQ}',
    private.convert_legacy_trainq(v.data->'trainQ',
      private.village_element(v.data, v.x, v.y)))
 where v.data->'troops' ?| array['chunin','jonin_tai','jonin_nin','jonin_gen','jonin']
    or v.data->'trainQ' @> '[{"unit":"chunin"}]'::jsonb
    or v.data->'trainQ' @> '[{"unit":"jonin_tai"}]'::jsonb
    or v.data->'trainQ' @> '[{"unit":"jonin_nin"}]'::jsonb
    or v.data->'trainQ' @> '[{"unit":"jonin_gen"}]'::jsonb
    or v.data->'trainQ' @> '[{"unit":"jonin"}]'::jsonb;
-- Marchas: elemento da aldeia de origem (fogo se a origem sumiu).
update private.marches m set troops = private.convert_legacy_troops(m.troops,
    coalesce((select private.village_element(fv.data, fv.x, fv.y)
                from private.villages fv where fv.id = m.from_v), 'fogo'))
 where m.troops ?| array['chunin','jonin_tai','jonin_nin','jonin_gen','jonin'];
-- Apoio estacionado de jogador (015): elemento da aldeia de origem.
-- Guardado por existência da tabela: se a 015 não estiver aplicada
-- neste banco, este bloco é pulado sem erro.
do $$
begin
  if to_regclass('private.stationed_troops') is not null then
    execute $sql$
      update private.stationed_troops st
         set troops = private.convert_legacy_troops(st.troops,
               coalesce((select private.village_element(fv.data, fv.x, fv.y)
                           from private.villages fv where fv.id = st.from_v),
                        'fogo'))
       where st.troops ?| array['chunin','jonin_tai','jonin_nin','jonin_gen','jonin']
    $sql$;
  end if;
end $$;
-- Apoio de abandonada estacionado (data.stationed_support): cada
-- entrada pelo elemento da aldeia de origem (from_v), senão o da
-- aldeia hospedeira. Na prática só tem genin, mas converte se houver.
do $$
declare v record; entry jsonb; new_arr jsonb; elem text;
begin
  for v in select id, x, y, data from private.villages
            where jsonb_typeof(data->'stationed_support') = 'array'
              and jsonb_array_length(data->'stationed_support') > 0
  loop
    new_arr := '[]'::jsonb;
    for entry in select value from jsonb_array_elements(v.data->'stationed_support') loop
      if entry->'troops' ?| array['chunin','jonin_tai','jonin_nin','jonin_gen','jonin'] then
        select private.village_element(fv.data, fv.x, fv.y) into elem
          from private.villages fv
         where fv.id = case when entry->>'from_v' ~ '^[0-9]+$'
                            then (entry->>'from_v')::bigint end;
        entry := jsonb_set(entry, '{troops}',
          private.convert_legacy_troops(entry->'troops',
            coalesce(elem, private.village_element(v.data, v.x, v.y))));
      end if;
      new_arr := new_arr || jsonb_build_array(entry);
    end loop;
    if new_arr is distinct from v.data->'stationed_support' then
      update private.villages
         set data = jsonb_set(data, '{stationed_support}', new_arr)
       where id = v.id;
    end if;
  end loop;
end $$;

-- ===== grants (iguais aos da 013/014) =====
revoke all on function private.units(), private.fresh_village(),
  private.ensure_abandoned(int,int)
  from public, anon, authenticated;
revoke all on function public.promote(bigint,text,int,text) from public, anon;
grant execute on function public.promote(bigint,text,int,text) to authenticated;
