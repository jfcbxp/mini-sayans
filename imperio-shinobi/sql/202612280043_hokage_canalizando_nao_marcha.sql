-- 043: Hokage canalizando o feixe/domo NÃO marcha junto com tropas.
-- Bug (João 2026-12-28): com o domo ativo ele conseguiu enviar o Hokage
-- junto, porque canalizando o status continua 'home' e public.march só
-- exigia status='home'. Correção em 3 camadas:
--  1) march/march_from_stationed rejeitam p_leader com apoio ativo;
--  2) support_tick quebra o apoio se o Hokage não estiver mais em casa
--     na origem (cobre o estado já bugado: domo ativo + Hokage marchando
--     -> feixe quebra, círculo volta, recarga de 2h);
--  3) cliente esconde o checkbox e avisa (ver index.html).
-- Idempotente. Aplicar depois da 042. Backup antes (pai).

create or replace function private.leader_channeling(p_uid uuid)
returns boolean language sql stable as $$
  select exists (select 1 from private.hokage_supports
                  where owner = p_uid and status = 'active'
                    and expires_ms > private.now_ms()) $$;
revoke all on function private.leader_channeling(uuid)
  from public, anon, authenticated;

-- support_tick (base 041): expira vencidos E quebra se o Hokage saiu
create or replace function private.support_tick() returns void
language plpgsql security definer set search_path = private, public as $$
declare s record;
begin
  perform private.support_resource_tick();
  for s in select hs.id from private.hokage_supports hs
            where hs.status = 'active'
              and not exists (select 1 from private.leaders l
                               where l.owner = hs.owner and l.alive
                                 and l.status in ('home','attuning')
                                 and coalesce(l.at_v, l.home_v) = hs.origin_v)
  loop
    perform private.support_finish(s.id, 'broken');
  end loop;
  for s in select id from private.hokage_supports
            where status = 'active' and expires_ms <= private.now_ms() loop
    perform private.support_finish(s.id, 'ended');
  end loop;
end $$;
revoke all on function private.support_tick()
  from public, anon, authenticated;

-- patch march + march_from_stationed: trava p_leader canalizando.
-- Âncora tolerante a espaçamento (banco vivo compacto), exatamente 1x.
do $$
declare def text; fn text; novo text;
begin
  foreach fn in array array[
    'public.march(bigint,int,int,text,jsonb,boolean)',
    'public.march_from_stationed(bigint,int,int,jsonb,boolean)']
  loop
    def := pg_get_functiondef(fn::regprocedure);
    if position('leader_channeling' in def) > 0 then continue; end if;
    novo := regexp_replace(def,
      '(perform\s+private\.process_due_events\(\);)',
      '\1 if coalesce(p_leader,false) and private.leader_channeling(uid) then raise exception ''Hokage está canalizando o feixe de apoio — cancele o feixe antes de marchar com ele''; end if;');
    if novo = def then
      raise exception '043 ancora nao encontrada em %', fn;
    end if;
    execute novo;
  end loop;
end $$;

-- estado já bugado (domo ativo com Hokage fora) quebra já na aplicação
select private.support_tick();
