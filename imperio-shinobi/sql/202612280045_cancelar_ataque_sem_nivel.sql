-- 045: cancelar ataque NÃO dá nível ao Hokage.
-- Bug (João 2026-12-28): cancelou o ataque e o Hokage subiu de nível
-- no retorno. Causa: march_cancel cria o retorno com
-- meta.cancelled_return=true, mas a regra de +1 nível no retorno
-- (032) só excluía leader_recall/conquest_return/stationed_return/
-- abandoned_support_return — cancelled_return faltava na lista.
-- Correção em 2 camadas (idempotente, âncoras tolerantes):
--  1) process_due_events: cancelled_return entra nas exceções
--     (cobre retornos já em andamento);
--  2) march_cancel: retorno passa a levar leader_recall=true também.
-- Backup antes de aplicar (pai). Aplicar depois da 044.

do $$
declare def text; novo text;
begin
  def := pg_get_functiondef('private.process_due_events()'::regprocedure);
  if position('cancelled_return' in def) = 0 then
    novo := regexp_replace(def,
      '(coalesce\(\(m\.meta->>''leader_recall''\)::boolean\s*,\s*false\))',
      '\1 or coalesce((m.meta->>''cancelled_return'')::boolean,false)');
    if novo = def then
      raise exception '045 ancora leader_recall nao encontrada em process_due_events';
    end if;
    execute novo;
  end if;

  def := pg_get_functiondef('public.march_cancel(bigint)'::regprocedure);
  if position('leader_recall' in def) = 0 then
    novo := regexp_replace(def,
      '(''cancelled_return''\s*,\s*true\s*,\s*''cancelled_march'')',
      '''cancelled_return'', true, ''leader_recall'', true, ''cancelled_march''');
    if novo = def then
      raise exception '045 ancora cancelled_return nao encontrada em march_cancel';
    end if;
    execute novo;
  end if;
end $$;

select private.process_due_events();
