-- Império Shinobi — migração 017: ALDEIAS ESPECIAIS DE DOUJUTSU
-- Aprovado pelo João (2026-12-27): aldeias abandonadas especiais raras
-- marcadas com olho no mapa, no lugar do bônus de recurso ⭐:
--   🔴 Aldeia do Olho Vermelho (Sharingan, 'sha')
--   ⚪ Aldeia do Olho Branco  (Byakugan,  'bya')
-- Raridade: ~3% das abandonadas semeadas (hash seed 17 % 33 = 0;
-- no mundo 100×100 são ~27 aldeias especiais),
-- metade de cada linhagem. Defesa forte: Chunin/Jonin já com doujutsu,
-- muralha/prédios altos. Nome próprio no mapa mesmo sem materializar.
--
-- DESPERTAR (decisão documentada): quem CONTROLA a aldeia especial, ao
-- promover Genin->Chunin em QUALQUER aldeia sua, cada Chunin tem ~15%
-- de nascer com o doujutsu da linhagem (controlando as duas: 15% no
-- total, meio a meio). Perdeu a aldeia especial -> para de nascer;
-- quem já despertou mantém para sempre.
-- HERANÇA: Chunin(olho)->Jonin mantém o olho; Sannin de Jonin com olho
-- vira sannin_sha/bya (Mangekyou/Byakugan máximo); Jonin->ANBU PERDE o
-- doujutsu (ANBU é espião, sem olho).
-- Chaves: sufixo _sha/_bya sobre as chaves da 016 (chunin_fogo_sha,
-- jonin_nin_fogo_sha, sannin_sha...). Stats: atk +10%; def +15%
-- (Sharingan, desvio) / +10% (Byakugan, golpe preciso). O resto do
-- poder é na batalha visual (cópia de jutsu, chakra bloqueado,
-- Amaterasu/Susano só Sannin Sharingan) e no mapa (Byakugan vê marchas
-- inimigas em raio 8 das próprias aldeias, via map_around).
--
-- process_due_events NÃO é substituída (versão viva diverge da 015):
-- tudo genérico (frente/defesa/stats por chave) já funciona; só o
-- sannin_from hardcoded ganha patch GUARDADO no fim (âncora da 015;
-- se não casar no corpo vivo, emite NOTICE e nada quebra — aí o pai
-- adapta o patch lendo o corpo vivo, NUNCA reescrevendo de memória).
-- Idempotente. NÃO executar sem backup + blocos exatos + inventário +
-- teste API + teste no jogo (fluxo combinado).

-- ===== linhagem determinística por coordenada =====
create or replace function private.doujutsu_kind(px int, py int) returns text
language sql immutable as $$
  select case
    when not private.seeded_abandoned(px, py) then null
    when abs(hashtextextended(px::text || ':' || py::text, 17)) % 33 <> 0 then null
    when abs(hashtextextended(px::text || ':' || py::text, 18)) % 2 = 0 then 'sha'
    else 'bya' end $$;

-- bônus ⭐ não coexiste com doujutsu: a especial substitui o bônus
create or replace function private.bonus_kind(px int, py int) returns text
language sql immutable as $$
  select case
    when private.doujutsu_kind(px, py) is not null then null
    when not private.seeded_abandoned(px, py) then null
    when abs(hashtextextended(px::text || ':' || py::text, 14)) % 25 <> 0 then null
    else (array['wood','clay','iron','all'])
      [1 + (abs(hashtextextended(px::text || ':' || py::text, 15)) % 4)]
  end $$;

-- ===== olho/elemento/frente/defesa por chave =====
create or replace function private.troop_eye(k text) returns text
language sql immutable as $$ select case
  when k like '%\_sha' then 'sha'
  when k like '%\_bya' then 'bya'
  else null end $$;
create or replace function private.troop_element(k text) returns text
language sql immutable as $$ select case
  when k ~ '^chunin_(fogo|agua|terra|raio|vento)(_(sha|bya))?$'
    then split_part(k,'_',2)
  when k ~ '^jonin_(tai|nin|gen)_(fogo|agua|terra|raio|vento)(_(sha|bya))?$'
    then split_part(k,'_',3)
  when k in ('sannin','sannin_sha','sannin_bya') then 'todos'
  else null end $$;
create or replace function private.unit_front(k text) returns int
language sql immutable as $$ select case
  when k like 'jonin\_nin%' then 2
  when k like 'jonin\_gen%' then 3
  when k in ('sannin','sannin_sha','sannin_bya','emissario','anbu') then 0
  else 1 end $$;
create or replace function private.def_factor(k text, f int) returns numeric
language sql immutable as $$ select case
  when k like 'sannin%' or k = 'emissario' then 1.0
  when k = 'anbu' then 0.4
  when private.unit_front(k) = f then 1.0
  when k like 'jonin%' then 0.4
  else 0.3 end $$;

-- ===== units: base 016 + variantes de olho (71 chaves) =====
create or replace function private.units() returns jsonb language sql immutable as $$
  select '{"genin":{"atk":25,"def":25,"spd":18,"loot":25,"pop":1,"cost":[60,30,40],"t":12,"req":{"barracks":1},"front":"tai"},"chunin_fogo":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"fogo"},"chunin_agua":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"agua"},"chunin_terra":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"terra"},"chunin_raio":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"raio"},"chunin_vento":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"vento"},"chunin":{"atk":55,"def":35,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","legacy":true},"jonin_tai_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"tai","spec":"taijutsu","elem":"fogo"},"jonin_tai_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"tai","spec":"taijutsu","elem":"agua"},"jonin_tai_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"tai","spec":"taijutsu","elem":"terra"},"jonin_tai_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"tai","spec":"taijutsu","elem":"raio"},"jonin_tai_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"tai","spec":"taijutsu","elem":"vento"},"jonin_nin_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"nin","spec":"ninjutsu","elem":"fogo"},"jonin_nin_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"nin","spec":"ninjutsu","elem":"agua"},"jonin_nin_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"nin","spec":"ninjutsu","elem":"terra"},"jonin_nin_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"nin","spec":"ninjutsu","elem":"raio"},"jonin_nin_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"nin","spec":"ninjutsu","elem":"vento"},"jonin_gen_fogo":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo","front":"gen","spec":"genjutsu","elem":"fogo"},"jonin_gen_agua":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua","front":"gen","spec":"genjutsu","elem":"agua"},"jonin_gen_terra":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra","front":"gen","spec":"genjutsu","elem":"terra"},"jonin_gen_raio":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio","front":"gen","spec":"genjutsu","elem":"raio"},"jonin_gen_vento":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento","front":"gen","spec":"genjutsu","elem":"vento"},"jonin_tai":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"tai","spec":"taijutsu","legacy":true},"jonin_nin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"nin","spec":"ninjutsu","legacy":true},"jonin_gen":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"gen","spec":"genjutsu","legacy":true},"jonin":{"atk":180,"def":120,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin","front":"tai","legacy":true},"anbu":{"atk":40,"def":40,"spd":9,"loot":0,"pop":2,"cost":[400,300,400],"t":60,"from_any":["jonin_tai_fogo","jonin_tai_agua","jonin_tai_terra","jonin_tai_raio","jonin_tai_vento","jonin_nin_fogo","jonin_nin_agua","jonin_nin_terra","jonin_nin_raio","jonin_nin_vento","jonin_gen_fogo","jonin_gen_agua","jonin_gen_terra","jonin_gen_raio","jonin_gen_vento","jonin_tai","jonin_nin","jonin_gen","jonin","jonin_tai_fogo_sha","jonin_tai_agua_sha","jonin_tai_terra_sha","jonin_tai_raio_sha","jonin_tai_vento_sha","jonin_nin_fogo_sha","jonin_nin_agua_sha","jonin_nin_terra_sha","jonin_nin_raio_sha","jonin_nin_vento_sha","jonin_gen_fogo_sha","jonin_gen_agua_sha","jonin_gen_terra_sha","jonin_gen_raio_sha","jonin_gen_vento_sha","jonin_tai_fogo_bya","jonin_tai_agua_bya","jonin_tai_terra_bya","jonin_tai_raio_bya","jonin_tai_vento_bya","jonin_nin_fogo_bya","jonin_nin_agua_bya","jonin_nin_terra_bya","jonin_nin_raio_bya","jonin_nin_vento_bya","jonin_gen_fogo_bya","jonin_gen_agua_bya","jonin_gen_terra_bya","jonin_gen_raio_bya","jonin_gen_vento_bya"]},"sannin":{"atk":600,"def":400,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0,"front":"all","elem":"todos"},"emissario":{"atk":30,"def":100,"spd":35,"loot":0,"pop":100,"cost":[20000,25000,20000],"t":180,"req":{"academia":1},"front":"all"},"chunin_fogo_sha":{"atk":61,"def":40,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"fogo","eye":"sha"},"chunin_agua_sha":{"atk":61,"def":40,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"agua","eye":"sha"},"chunin_terra_sha":{"atk":61,"def":40,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"terra","eye":"sha"},"chunin_raio_sha":{"atk":61,"def":40,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"raio","eye":"sha"},"chunin_vento_sha":{"atk":61,"def":40,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"vento","eye":"sha"},"jonin_tai_fogo_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_sha","front":"tai","spec":"taijutsu","elem":"fogo","eye":"sha"},"jonin_tai_agua_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_sha","front":"tai","spec":"taijutsu","elem":"agua","eye":"sha"},"jonin_tai_terra_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_sha","front":"tai","spec":"taijutsu","elem":"terra","eye":"sha"},"jonin_tai_raio_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_sha","front":"tai","spec":"taijutsu","elem":"raio","eye":"sha"},"jonin_tai_vento_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_sha","front":"tai","spec":"taijutsu","elem":"vento","eye":"sha"},"jonin_nin_fogo_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_sha","front":"nin","spec":"ninjutsu","elem":"fogo","eye":"sha"},"jonin_nin_agua_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_sha","front":"nin","spec":"ninjutsu","elem":"agua","eye":"sha"},"jonin_nin_terra_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_sha","front":"nin","spec":"ninjutsu","elem":"terra","eye":"sha"},"jonin_nin_raio_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_sha","front":"nin","spec":"ninjutsu","elem":"raio","eye":"sha"},"jonin_nin_vento_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_sha","front":"nin","spec":"ninjutsu","elem":"vento","eye":"sha"},"jonin_gen_fogo_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_sha","front":"gen","spec":"genjutsu","elem":"fogo","eye":"sha"},"jonin_gen_agua_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_sha","front":"gen","spec":"genjutsu","elem":"agua","eye":"sha"},"jonin_gen_terra_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_sha","front":"gen","spec":"genjutsu","elem":"terra","eye":"sha"},"jonin_gen_raio_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_sha","front":"gen","spec":"genjutsu","elem":"raio","eye":"sha"},"jonin_gen_vento_sha":{"atk":198,"def":138,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_sha","front":"gen","spec":"genjutsu","elem":"vento","eye":"sha"},"sannin_sha":{"atk":660,"def":460,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0,"front":"all","elem":"todos","eye":"sha"},"chunin_fogo_bya":{"atk":61,"def":38,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"fogo","eye":"bya"},"chunin_agua_bya":{"atk":61,"def":38,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"agua","eye":"bya"},"chunin_terra_bya":{"atk":61,"def":38,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"terra","eye":"bya"},"chunin_raio_bya":{"atk":61,"def":38,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"raio","eye":"bya"},"chunin_vento_bya":{"atk":61,"def":38,"spd":18,"loot":15,"pop":1,"cost":[150,100,150],"t":30,"from":"genin","req":{"barracks":5},"front":"tai","elem":"vento","eye":"bya"},"jonin_tai_fogo_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_bya","front":"tai","spec":"taijutsu","elem":"fogo","eye":"bya"},"jonin_tai_agua_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_bya","front":"tai","spec":"taijutsu","elem":"agua","eye":"bya"},"jonin_tai_terra_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_bya","front":"tai","spec":"taijutsu","elem":"terra","eye":"bya"},"jonin_tai_raio_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_bya","front":"tai","spec":"taijutsu","elem":"raio","eye":"bya"},"jonin_tai_vento_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_bya","front":"tai","spec":"taijutsu","elem":"vento","eye":"bya"},"jonin_nin_fogo_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_bya","front":"nin","spec":"ninjutsu","elem":"fogo","eye":"bya"},"jonin_nin_agua_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_bya","front":"nin","spec":"ninjutsu","elem":"agua","eye":"bya"},"jonin_nin_terra_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_bya","front":"nin","spec":"ninjutsu","elem":"terra","eye":"bya"},"jonin_nin_raio_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_bya","front":"nin","spec":"ninjutsu","elem":"raio","eye":"bya"},"jonin_nin_vento_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_bya","front":"nin","spec":"ninjutsu","elem":"vento","eye":"bya"},"jonin_gen_fogo_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_fogo_bya","front":"gen","spec":"genjutsu","elem":"fogo","eye":"bya"},"jonin_gen_agua_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_agua_bya","front":"gen","spec":"genjutsu","elem":"agua","eye":"bya"},"jonin_gen_terra_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_terra_bya","front":"gen","spec":"genjutsu","elem":"terra","eye":"bya"},"jonin_gen_raio_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_raio_bya","front":"gen","spec":"genjutsu","elem":"raio","eye":"bya"},"jonin_gen_vento_bya":{"atk":198,"def":132,"spd":10,"loot":10,"pop":2,"cost":[600,400,600],"t":120,"req":{"barracks":15},"from":"chunin_vento_bya","front":"gen","spec":"genjutsu","elem":"vento","eye":"bya"},"sannin_bya":{"atk":660,"def":440,"spd":10,"loot":20,"pop":5,"cost":[0,0,0],"t":0,"front":"all","elem":"todos","eye":"bya"}}'::jsonb $$;

create or replace function private.ensure_abandoned(px int, py int) returns bigint
language plpgsql as $$
declare vid bigint; d jsonb; h int; dist_p numeric; age_d numeric;
  genin_n int; wall_n int; tier int; eye text; elem text; vname text;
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
  elem := private.village_element('{}'::jsonb, px, py);
  eye := private.doujutsu_kind(px, py);
  vname := 'Aldeia abandonada';
  d := d || jsonb_build_object('element', elem,
    'bonus', case when eye is null then private.bonus_kind(px, py) end,
    'abandoned', true, 'trainQ', '[]'::jsonb,
    'stationed_support', '[]'::jsonb, 'support_cooldown_until', 0);
  if eye is not null then
    -- aldeia especial de doujutsu: defesa forte com Jonin de olho
    vname := case eye when 'sha' then 'Aldeia do Olho Vermelho'
                      else 'Aldeia do Olho Branco' end;
    d := d || jsonb_build_object('doujutsu', eye, 'doujutsu_seeded', true);
    d := jsonb_set(d, '{troops}', (d->'troops') || jsonb_build_object(
      'chunin_'||elem||'_'||eye, 6 + tier*6,
      'jonin_nin_'||elem||'_'||eye, 2 + tier*2,
      'jonin_tai_'||elem||'_'||eye, 1 + tier));
    d := jsonb_set(d, array['b','wall'],
      to_jsonb(greatest(coalesce((d->'b'->>'wall')::int,0), 3 + tier*2)));
    d := jsonb_set(d, array['b','main'],
      to_jsonb(greatest(coalesce((d->'b'->>'main')::int,0), 5 + tier*3)));
    d := jsonb_set(d, array['b','barracks'],
      to_jsonb(greatest(coalesce((d->'b'->>'barracks')::int,0), 5 + tier*4)));
  end if;
  insert into private.villages(owner, name, x, y, data)
    values (null, vname, px, py, d)
    on conflict (x, y) do nothing returning id into vid;
  if vid is null then select id into vid from private.villages where x = px and y = py; end if;
  return vid;
end $$;

create or replace function public.promote(p_village bigint, p_from text, p_qty int,
  p_spec text default null)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; target text; cfg jsonb; cost numeric[]; k text;
  eye_kinds text[]; awakened int := 0; awakened2 int := 0; i int; q_entries jsonb;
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
  elsif p_from ~ '^chunin_(fogo|agua|terra|raio|vento)(_(sha|bya))?$' then
    -- Jonin herda elemento E doujutsu do Chunin sacrificado
    target := case spec
      when 'taijutsu' then 'jonin_tai_' || split_part(p_from,'_',2)
      when 'tai' then 'jonin_tai_' || split_part(p_from,'_',2)
      when 'ninjutsu' then 'jonin_nin_' || split_part(p_from,'_',2)
      when 'nin' then 'jonin_nin_' || split_part(p_from,'_',2)
      when 'genjutsu' then 'jonin_gen_' || split_part(p_from,'_',2)
      when 'gen' then 'jonin_gen_' || split_part(p_from,'_',2)
      else null end;
    if target is not null and split_part(p_from,'_',3) in ('sha','bya') then
      target := target || '_' || split_part(p_from,'_',3);
    end if;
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
  elsif p_from ~ '^jonin(_(tai|nin|gen))?(_(fogo|agua|terra|raio|vento))?(_(sha|bya))?$' then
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
  -- DESPERTAR: quem controla aldeia especial, ao promover Genin->Chunin
  -- em QUALQUER aldeia sua, cada Chunin tem ~15% de nascer com o
  -- doujutsu da linhagem (as duas linhagens: 15% no total, meio a meio).
  q_entries := jsonb_build_array(jsonb_build_object('unit',target,'left',p_qty,
      'per',(cfg->>'t')::numeric*60/speed,
      'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint));
  if p_from = 'genin' then
    select array_agg(distinct data->>'doujutsu') into eye_kinds
      from private.villages
     where owner = uid and data->>'doujutsu' in ('sha','bya');
    if eye_kinds is not null and array_length(eye_kinds,1) >= 1 then
      for i in 1..p_qty loop
        if random() < 0.15 then
          if array_length(eye_kinds,1) = 1 or random() < 0.5
          then awakened := awakened + 1;
          else awakened2 := awakened2 + 1; end if;
        end if;
      end loop;
      q_entries := '[]'::jsonb;
      if p_qty - awakened - awakened2 > 0 then
        q_entries := q_entries || jsonb_build_array(jsonb_build_object(
          'unit',target,'left',p_qty-awakened-awakened2,
          'per',(cfg->>'t')::numeric*60/speed,
          'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint));
      end if;
      if awakened > 0 then
        q_entries := q_entries || jsonb_build_array(jsonb_build_object(
          'unit',target||'_'||eye_kinds[1],'left',awakened,
          'per',(cfg->>'t')::numeric*60/speed,
          'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint));
      end if;
      if awakened2 > 0 then
        q_entries := q_entries || jsonb_build_array(jsonb_build_object(
          'unit',target||'_'||eye_kinds[2],'left',awakened2,
          'per',(cfg->>'t')::numeric*60/speed,
          'next', private.now_ms() + ((cfg->>'t')::numeric*60000/speed)::bigint));
      end if;
    end if;
  end if;
  v.data := jsonb_set(v.data, '{trainQ}', (v.data->'trainQ') || q_entries);
  update private.villages set data = v.data where id = v.id;
  return jsonb_build_object('ok',true,'target',target,
    'awakened', awakened + awakened2,
    'eye', case when awakened + awakened2 > 0 then eye_kinds[1] end);
end $$;

create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record; marches jsonb; revealed jsonb; posts jsonb;
  mycid bigint := private.my_clan(auth.uid());
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        oc.tag as clan_tag,
        case when v.owner is null then null
             when v.owner = auth.uid() then 'self'
             when mycid is not null and oc.id = mycid then 'own_clan'
             else (select d.relation from private.clan_diplomacy d
                    where d.clan_id = mycid and d.other_tag = oc.tag)
        end as relation,
        private.village_element(v.data, v.x, v.y) as element,
        coalesce(v.data->>'bonus',
          case when v.owner is null then private.bonus_kind(v.x, v.y) end)
          as bonus,
        coalesce(v.data->>'doujutsu', private.doujutsu_kind(v.x, v.y))
          as doujutsu,
        coalesce((select sum((e.value::int)*(e.value::int)*2 + (e.value::int)*3)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as points,
        coalesce((select sum(e.value::int)
                    from jsonb_each_text(coalesce(v.data->'b','{}'::jsonb)) e
                   where e.key in ('main','barracks','wood','clay','iron','farm','warehouse','wall','monument','academia','hideout','market')
                     and e.value ~ '^-?[0-9]+$'), 0)::int as levels,
        coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
                    from jsonb_array_elements(
                      coalesce(v.data->'stationed_support','[]'::jsonb)) s),0)::int
          as stationed_support_genin
        into r
        from private.villages v
        left join private.players p on p.user_id = v.owner
        left join private.clan_members ocm on ocm.user_id = v.owner
        left join private.clans oc on oc.id = ocm.clan_id
       where v.x = xx and v.y = yy;
      if found then out := out || jsonb_build_array(to_jsonb(r));
      elsif private.seeded_abandoned(xx,yy) then
        out := out || jsonb_build_array(jsonb_build_object(
          'x',xx,'y',yy,
          'name', case private.doujutsu_kind(xx,yy)
                    when 'sha' then 'Aldeia do Olho Vermelho'
                    when 'bya' then 'Aldeia do Olho Branco'
                    else 'Aldeia abandonada' end,
          'owner',null,
          'clan_tag',null,'relation',null,
          'element', private.village_element('{}'::jsonb, xx, yy),
          'bonus', private.bonus_kind(xx, yy),
          'doujutsu', private.doujutsu_kind(xx, yy),
          'points', case when private.doujutsu_kind(xx,yy) is not null
                      then 320 + (abs(hashtextextended(xx::text||':'||yy::text,7))%5)*40
                      else 30 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2)*5 end,
          'levels', case when private.doujutsu_kind(xx,yy) is not null then 34
                      else 6 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2) end,
          'stationed_support_genin', 0));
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
    and (exists (select 1 from private.anbu_posts ap
      where ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and (sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
          or sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5))
      -- BYAKUGAN: quem controla a Aldeia do Olho Branco enxerga marchas
      -- inimigas num raio de 8 campos das próprias aldeias (só marchas,
      -- mesmo formato do ANBU; nenhum dado extra vaza)
      or (exists (select 1 from private.villages bv
            where bv.owner = auth.uid() and bv.data->>'doujutsu' = 'bya')
          and exists (select 1 from private.villages mv
            where mv.owner = auth.uid()
              and (sqrt(power(fv.x-mv.x,2)+power(fv.y-mv.y,2)) <= 8
                or sqrt(power(tv.x-mv.x,2)+power(tv.y-mv.y,2)) <= 8))));
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

create or replace function public.player_profile(p_name text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); target record; my_points int; rank_n int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into target from private.players
   where lower(name) = lower(btrim(coalesce(p_name,'')));
  if not found then raise exception 'jogador não encontrado'; end if;
  select coalesce(sum(private.village_points(data)),0) into my_points
    from private.villages where owner = target.user_id;
  select count(*) + 1 into rank_n from private.players p
   where coalesce((select sum(private.village_points(v.data))
                     from private.villages v where v.owner = p.user_id),0)
         > my_points;
  return jsonb_build_object(
    'name', target.name,
    'me', target.user_id = uid,
    'since_ms', (extract(epoch from target.created_at) * 1000)::bigint,
    'points', my_points,
    'rank', rank_n,
    'od_atk', target.od_atk, 'od_def', target.od_def,
    'od_total', target.od_atk + target.od_def,
    'clan', (select jsonb_build_object('name', c.name, 'tag', c.tag,
                                        'role', cm.role)
               from private.clan_members cm
               join private.clans c on c.id = cm.clan_id
              where cm.user_id = target.user_id),
    'relation', case
      when target.user_id = uid then 'self'
      when private.my_clan(uid) is not null
       and private.my_clan(target.user_id) = private.my_clan(uid)
        then 'own_clan'
      else (select d.relation from private.clan_diplomacy d
              join private.clans c on c.tag = d.other_tag
              join private.clan_members cm on cm.clan_id = c.id
             where d.clan_id = private.my_clan(uid)
               and cm.user_id = target.user_id) end,
    'villages', coalesce((select jsonb_agg(jsonb_build_object(
        'name', v.name, 'x', v.x, 'y', v.y,
        'points', private.village_points(v.data),
        'element', private.village_element(v.data, v.x, v.y),
        'bonus', v.data->>'bonus',
        'doujutsu', coalesce(v.data->>'doujutsu', private.doujutsu_kind(v.x, v.y))) order by private.village_points(v.data) desc)
      from private.villages v where v.owner = target.user_id), '[]'::jsonb));
end $$;

-- ===== dados existentes nas coordenadas especiais =====
-- Marca a linhagem (e tira o bônus); abandonada ainda genérica ganha
-- nome/defesa de especial UMA vez (guard doujutsu_seeded). Aldeia de
-- jogador na coordenada só ganha a linhagem, sem tropas de presente.
update private.villages v
   set name = case when v.owner is null and v.name = 'Aldeia abandonada'
              then case private.doujutsu_kind(v.x,v.y)
                     when 'sha' then 'Aldeia do Olho Vermelho'
                     else 'Aldeia do Olho Branco' end
              else v.name end,
       data = (v.data - 'bonus')
              || jsonb_build_object('doujutsu', private.doujutsu_kind(v.x,v.y))
 where private.doujutsu_kind(v.x,v.y) is not null
   and v.data->>'doujutsu' is distinct from private.doujutsu_kind(v.x,v.y);
do $$
declare v record; eye text; elem text;
begin
  for v in select * from private.villages
            where owner is null
              and private.doujutsu_kind(x,y) is not null
              and not coalesce((data->>'doujutsu_seeded')::boolean,false)
  loop
    eye := private.doujutsu_kind(v.x,v.y);
    elem := private.village_element(v.data, v.x, v.y);
    update private.villages set data =
      jsonb_set(jsonb_set(jsonb_set(
        v.data || jsonb_build_object('doujutsu',eye,'doujutsu_seeded',true),
        '{troops}', coalesce(v.data->'troops','{}'::jsonb) || jsonb_build_object(
          'chunin_'||elem||'_'||eye,
            coalesce((v.data->'troops'->>('chunin_'||elem||'_'||eye))::int,0) + 8,
          'jonin_nin_'||elem||'_'||eye,
            coalesce((v.data->'troops'->>('jonin_nin_'||elem||'_'||eye))::int,0) + 3,
          'jonin_tai_'||elem||'_'||eye,
            coalesce((v.data->'troops'->>('jonin_tai_'||elem||'_'||eye))::int,0) + 2)),
        array['b','wall'],
        to_jsonb(greatest(coalesce((v.data->'b'->>'wall')::int,0),4))),
        array['b','barracks'],
        to_jsonb(greatest(coalesce((v.data->'b'->>'barracks')::int,0),6)))
     where id = v.id;
  end loop;
end $$;

-- ===== patch guardado: Sannin herda o olho (sannin_from genérico) =====
do $$
declare def text; anchor text; repl text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise notice '017: process_due_events não existe — patch sannin pulado'; return; end if;
  if position('sannin_eye' in def) > 0 then
    raise notice '017: patch sannin já aplicado'; return; end if;
  anchor := $a$sannin_from := case
        when coalesce((survivors->>'jonin_tai')::int,0) > 0 then 'jonin_tai'
        when coalesce((survivors->>'jonin_nin')::int,0) > 0 then 'jonin_nin'
        when coalesce((survivors->>'jonin_gen')::int,0) > 0 then 'jonin_gen'
        when coalesce((survivors->>'jonin')::int,0) > 0 then 'jonin'
        else null end;$a$;
  if position(anchor in def) = 0 then
    raise notice '017 PATCH SANNIN NÃO APLICADO: âncora não casou no corpo vivo — adaptar manualmente';
    return; end if;
  repl := $r$select key into sannin_from from jsonb_each_text(survivors)
        where key like 'jonin%' and value::int > 0
        order by value::int desc limit 1;$r$;
  def := replace(def, anchor, repl);
  anchor := $a$        survivors := jsonb_set(survivors, '{sannin}',
          to_jsonb(coalesce((survivors->>'sannin')::int,0) + 1));$a$;
  if position(anchor in def) = 0 then
    raise notice '017 PATCH SANNIN NÃO APLICADO: âncora 2 não casou — adaptar manualmente';
    return; end if;
  repl := $r$declare sannin_eye text := coalesce('_' || private.troop_eye(sannin_from), '');
        begin
        survivors := jsonb_set(survivors, array['sannin' || sannin_eye],
          to_jsonb(coalesce((survivors->>('sannin' || sannin_eye))::int,0) + 1));
        end;$r$;
  def := replace(def, anchor, repl);
  execute def;
  raise notice '017: patch sannin aplicado (Jonin com olho vira sannin_sha/bya)';
end $$;

revoke all on function private.doujutsu_kind(int,int), private.bonus_kind(int,int),
  private.troop_eye(text), private.troop_element(text),
  private.unit_front(text), private.def_factor(text,int),
  private.units(), private.ensure_abandoned(int,int)
  from public, anon, authenticated;
revoke all on function public.promote(bigint,text,int,text),
  public.map_around(int,int), public.player_profile(text) from public, anon;
grant execute on function public.promote(bigint,text,int,text),
  public.map_around(int,int), public.player_profile(text) to authenticated;
