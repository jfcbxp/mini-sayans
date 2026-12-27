-- Império Shinobi — migração 035: feridos por PROBABILIDADE (João 2026-12-27)
-- Bug: floor(perdas * 0.40) — atacar aldeia vazia perde 1 (defesa base)
-- e floor(0.4)=0, ou seja 1 SEMPRE morria e nunca ficava ferido.
-- Correção: arredondamento probabilístico (stochastic rounding):
--   feridos = floor(perdas*pct) + 1 com probabilidade = parte fracionária.
-- Ex.: atacante 1 baixa -> 40% ferido / 60% morto; 2 baixas -> 80% 1 ferido;
--      3 baixas -> 1 ferido + 20% de outro; 5 baixas -> 2 feridos exatos.
-- Defensor em casa idem com 55%: 1 baixa -> 55% ferido.
-- Valor esperado continua exatamente 40%/55% das perdas. Não é garantia.
-- Idempotente (marker wounded_roll). Backup antes de aplicar, como sempre.

create or replace function private.wounded_roll(loss int, pct numeric)
returns int language sql volatile as $$
  select case when coalesce(loss,0) <= 0 then 0
    else floor(loss * pct)::int
       + case when random() < (loss * pct - floor(loss * pct)) then 1 else 0 end
    end $$;
revoke all on function private.wounded_roll(int,numeric)
  from public, anon, authenticated;

do $$
declare def text; n1 int; n2 int;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'process_due_events';
  if def is null then raise exception '035: process_due_events não existe'; end if;
  if position('wounded_roll' in def) > 0 then
    raise notice '035: já aplicado'; return; end if;

  -- atacante: floor(greatest(0, enviados - sobreviventes) * 0.40)::int
  def := regexp_replace(def,
    'floor\(\s*greatest\(0,\s*e\.value::int\s*-\s*coalesce\(\(survivors->>e\.key\)::int,\s*0\)\)\s*\*\s*0\.40\)::int',
    'private.wounded_roll(greatest(0, e.value::int - coalesce((survivors->>e.key)::int,0)), 0.40)');
  n1 := (select count(*) from regexp_matches(def, 'wounded_roll\(greatest\(0, e\.value', 'g'));

  -- defensor: floor(greatest(0, próprios antes - próprios depois) * 0.55)::int
  def := regexp_replace(def,
    'floor\(\s*greatest\(0,\s*e\.value::int\s*-\s*coalesce\(\(tv\.data->''troops''->>e\.key\)::int,\s*0\)\)\s*\*\s*0\.55\)::int',
    'private.wounded_roll(greatest(0, e.value::int - coalesce((tv.data->''troops''->>e.key)::int,0)), 0.55)');
  n2 := (select count(*) from regexp_matches(def, 'wounded_roll\(greatest', 'g'));

  if n1 <> 1 or n2 <> 2 then
    raise exception '035 anchor feridos: atacante=% total=% (esperado 1/2) — nada aplicado', n1, n2;
  end if;
  execute def;
  raise notice '035: feridos probabilísticos aplicados (atacante 40%%, defensor 55%%)';
end $$;
