-- 020: remove elemento da aldeia (João 2026-12-27). Elemento é por ninja
-- (promoção Genin->Chunin, Jonin herda). Fator aldeia x aldeia neutralizado.
do $$
declare def text;
begin
  select pg_get_functiondef(p.oid) into def from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='private' and p.proname='process_due_events';
  def := replace(def, 'elem_f := private.element_factor(atk_elem, def_elem);', 'elem_f := 1; -- 020 sem elemento de aldeia');
  execute def;
end $$;
