-- 021: Monumento do Hokage max 1, igual Estatua do Paladino (Joao 2026-12-27)
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='private' and p.proname='buildings';
  def := replace(def, '"monument":{"max":5', '"monument":{"max":1');
  execute def;
end $$;
