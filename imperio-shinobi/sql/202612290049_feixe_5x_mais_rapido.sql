-- Império Shinobi — migração 049: feixe do Hokage 5x mais rápido
-- João 2026-12-29: "O feixe tem que viajar 5x mais rápido do que está hoje".
-- Antes: 3 min/campo (mínimo 3 min). Agora: 36 s/campo (mínimo 36 s),
-- ou seja, 1/30 do tempo de marcha de referência (Genin 18 min/campo).
-- Feixe já viajando na aplicação acelera o restante /5, preservando a
-- fração já percorrida na animação e a duração total do domo.
-- Idempotente: se a fórmula já é a nova, nada é reacelerado.
-- Backup antes de aplicar, como sempre. SQL também em imperio-shinobi/sql/.

do $$
declare
  def text;
  novo text;
  ja_novo boolean;
  agora bigint := private.now_ms();
begin
  select pg_get_functiondef(p.oid) into def
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and p.proname = 'hokage_support_start';
  if def is null then
    raise exception '049: hokage_support_start não existe — nada aplicado';
  end if;

  ja_novo := position('dist * 36 * 1000' in def) > 0;
  if ja_novo then
    raise notice '049: feixe já viaja a 36 s/campo';
    return;
  end if;

  novo := regexp_replace(def,
    'travel_ms\s*:=\s*greatest\(\s*3\s*\*\s*60\s*\*\s*1000\s*,\s*round\(dist\s*\*\s*3\s*\*\s*60\s*\*\s*1000\)::bigint\s*\);',
    'travel_ms := greatest(36 * 1000, round(dist * 36 * 1000)::bigint);');
  if novo = def or position('dist * 36 * 1000' in novo) = 0 then
    raise exception '049 anchor travel_ms — nada aplicado';
  end if;
  novo := replace(novo,
    'feixe viaja 1/6 da marcha: Genin 18min/campo -> 3min/campo, mín. 3min',
    'feixe viaja 1/30 da marcha: Genin 18min/campo -> 36s/campo, mín. 36s');
  execute novo;

  -- Feixe em trânsito: restante /5. depart_ms é recalculado para a
  -- duração total virar a antiga /5 (a cauda no fim do domo usa
  -- arrive_ms - depart_ms, então ela também fica 5x mais rápida) sem
  -- mudar a fração do caminho já desenhada. expires_ms anda junto com
  -- arrive_ms: a duração do domo (e o dreno de chakra) não muda.
  update private.hokage_supports s
     set depart_ms = (agora + ceil((s.arrive_ms - agora) / 5.0)::bigint)
                     - ceil((s.arrive_ms - s.depart_ms) / 5.0)::bigint,
         expires_ms = s.expires_ms
                      - ((s.arrive_ms - agora)
                         - ceil((s.arrive_ms - agora) / 5.0)::bigint),
         res_last_ms = least(coalesce(s.res_last_ms,
                               agora + ceil((s.arrive_ms - agora) / 5.0)::bigint),
                             agora + ceil((s.arrive_ms - agora) / 5.0)::bigint),
         arrive_ms = agora + ceil((s.arrive_ms - agora) / 5.0)::bigint
   where s.status = 'active' and s.arrive_ms > agora;
end $$;
