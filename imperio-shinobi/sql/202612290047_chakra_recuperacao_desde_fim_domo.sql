-- Império Shinobi — migração 047: recuperação de chakra desde o fim do domo
-- Bug (João 2026-12-29): acordou com chakra 0%. O domo expirou com
-- ninguém online; support_tick só encerrou no login da manhã e
-- support_finish gravava finished_ms/chakra_updated_ms = hora do
-- processamento, então a recuperação começava no login, não no fim
-- do domo. Correção: encerramento por expiração vale em expires_ms,
-- a derivação trata apoio ativo já vencido como encerrado em
-- expires_ms e repara registros encerrados tarde. Idempotente.
-- Backup antes de aplicar, como sempre.

-- chakra atual (0..1): drena no domo; fora dele recupera desde o
-- instante real do fim (expires_ms na expiração), mesmo que o
-- encerramento só seja processado horas depois.
create or replace function private.leader_chakra_pct(l private.leaders)
returns numeric language plpgsql stable as $$
declare s record; now bigint := private.now_ms();
  full_ms numeric := greatest(1, least(10, coalesce(l.level,1))) * 3600000.0;
  start_pct numeric; finish_ms bigint; remaining numeric;
begin
  if not coalesce(l.alive,false) then return 0; end if;
  select * into s from private.hokage_supports
   where owner = l.owner and status = 'active' and expires_ms > now
   order by id desc limit 1;
  if found then
    start_pct := coalesce(s.chakra_start_pct,
      least(1, greatest(0,(s.expires_ms - s.arrive_ms)::numeric
        / (greatest(1,least(10,s.level)) * 3600000.0))));
    return least(1, greatest(0, start_pct
      - greatest(0, now - s.arrive_ms)::numeric
        / (greatest(1,least(10,s.level)) * 3600000.0)));
  end if;
  -- último apoio encerrado ou ativo já vencido (tick ainda não rodou)
  select * into s from private.hokage_supports
   where owner = l.owner and chakra_start_pct is not null
     and (status <> 'active' or expires_ms <= now)
   order by id desc limit 1;
  if found then
    finish_ms := case
      when s.status = 'active' then s.expires_ms
      when s.status = 'ended'
        then least(coalesce(s.finished_ms, s.expires_ms), s.expires_ms)
      else coalesce(s.finished_ms, s.cooldown_until - 2 * 3600000,
                    s.expires_ms) end;
    -- sucessor criado depois do apoio não herda o chakra gasto
    if coalesce(l.created_ms, 0) <= finish_ms
       and (finish_ms >= coalesce(l.chakra_updated_ms, 0)
            or coalesce(s.finished_ms, 0)
                 >= coalesce(l.chakra_updated_ms, 0)
            or l.chakra_updated_ms is null) then
      remaining := least(1, greatest(0, s.chakra_start_pct
        - greatest(0, least(finish_ms, s.expires_ms) - s.arrive_ms)::numeric
          / (greatest(1,least(10,s.level)) * 3600000.0)));
      return least(1, remaining
        + greatest(0, now - finish_ms)::numeric / full_ms);
    end if;
  end if;
  return least(1, greatest(0, coalesce(l.chakra_pct,1)
    + greatest(0, now - coalesce(l.chakra_updated_ms, now))::numeric
      / full_ms));
end $$;
revoke all on function private.leader_chakra_pct(private.leaders)
  from public, anon, authenticated;

-- encerrar: expiração liquida em expires_ms (não na hora em que o
-- tick finalmente roda); cancelar/quebrar liquida na hora.
create or replace function private.support_finish(p_id bigint, p_status text)
returns void language plpgsql security definer
set search_path = private, public as $$
declare s record; v record; k text; n int; now bigint := private.now_ms();
  eff_ms bigint; remaining numeric;
begin
  perform private.support_grant_resources(p_id);
  select * into s from private.hokage_supports
   where id = p_id and status = 'active' for update;
  if not found then return; end if;
  eff_ms := case when p_status = 'ended'
                 then least(now, s.expires_ms) else now end;
  select * into v from private.villages where id = s.origin_v for update;
  if found then
    v.data := private.tick_data(v.data);
    for k, n in select key, value::int
                  from jsonb_each_text(s.circle) where value::int > 0 loop
      v.data := jsonb_set(v.data, array['troops', k],
        to_jsonb(coalesce((v.data->'troops'->>k)::int,0) + n));
    end loop;
    update private.villages set data = v.data where id = v.id;
  end if;
  remaining := least(1, greatest(0,
    coalesce(s.chakra_start_pct, 1)
    - greatest(0, least(eff_ms, s.expires_ms) - s.arrive_ms)::numeric
      / (greatest(1,least(10,s.level)) * 3600000.0)));
  update private.leaders
     set chakra_pct = remaining, chakra_updated_ms = eff_ms
   where owner = s.owner and alive
     and coalesce(created_ms, 0) <= eff_ms;
  update private.hokage_supports
     set status = p_status, finished_ms = eff_ms, cooldown_until = null
   where id = p_id;
end $$;
revoke all on function private.support_finish(bigint,text)
  from public, anon, authenticated;

-- reparo do estado já afetado: apoio encerrado por expiração mas
-- processado tarde (finished_ms > expires_ms) volta a valer no fim
-- do domo, e o chakra do Hokage liquida nesse instante.
update private.leaders l
   set chakra_pct = least(1, greatest(0,
         coalesce(s.chakra_start_pct, 1)
         - greatest(0, s.expires_ms - s.arrive_ms)::numeric
           / (greatest(1,least(10,s.level)) * 3600000.0))),
       chakra_updated_ms = s.expires_ms
  from private.hokage_supports s
 where s.owner = l.owner and l.alive
   and s.status = 'ended' and s.finished_ms > s.expires_ms
   and coalesce(l.created_ms, 0) <= s.expires_ms
   and coalesce(l.chakra_updated_ms, 0) >= s.finished_ms
   and not exists (select 1 from private.hokage_supports s2
                    where s2.owner = s.owner and s2.id > s.id);
update private.hokage_supports
   set finished_ms = expires_ms
 where status = 'ended' and finished_ms > expires_ms;

select private.support_tick();
