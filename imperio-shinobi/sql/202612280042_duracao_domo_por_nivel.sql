-- Império Shinobi — migração 042: duração do domo por nível do Hokage
-- João 2026-12-28: duração = +1h por nível (Nv1 1h … Nv5 5h … Nv10 10h),
-- contada a partir da chegada do feixe. Sem bônus de círculo na duração.
-- Idempotente. Backup antes de aplicar, como sempre.

do $$
declare def text; newdef text;
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'hokage_support_start';
  if def is null then raise exception '042: hokage_support_start não existe'; end if;
  if position('dur_ms := l.level * 3600 * 1000' in def) = 0 then
    newdef := regexp_replace(def,
      'dur_ms := round\(\(60 \+ 15 \* l\.level[\s\S]*?\* 60 \* 1000\)::bigint;',
      'dur_ms := l.level * 3600 * 1000;');
    if newdef = def
       or position('dur_ms := l.level * 3600 * 1000' in newdef) = 0 then
      raise exception '042 anchor dur_ms — nada aplicado'; end if;
    execute newdef;
  end if;
end $$;

-- domo/feixe já ativo: estende se a nova duração (nível horas desde a
-- chegada) for maior que o fim atual; nunca encurta nem revive expirado
update private.hokage_supports
   set expires_ms = greatest(expires_ms, arrive_ms + level * 3600000)
 where status = 'active' and expires_ms > private.now_ms();
