-- 022: envio direto de recursos do Mercado (Tribal Wars clássico).
-- João aprovou 2026-12-27. NÃO aplicar sem backup + blocos exatos do
-- agente principal; publicar cliente só depois da RPC ao vivo.
--
-- Regras:
-- * public.market_send(p_village, p_x, p_y, p_cargo jsonb [madeira,argila,ferro])
-- * Origem precisa ser do jogador e ter Mercado >= 1.
-- * Destino precisa existir e ser de jogador (própria outra aldeia ou de
--   outro jogador). Aldeia abandonada/sem dono é recusada (como no TW);
--   destino inexistente NÃO é materializado.
-- * Cargo: 3 inteiros >= 0, soma > 0. Recursos conferidos com lazy res
--   (tick_data). Comerciantes livres = nível - merchants_used (ofertas
--   abertas + caravanas meta.trade com home_v = origem, 014);
--   necessários = ceil(total/1000).
-- * Caravana igual às de oferta: kind 'return', loot = cargo,
--   meta {trade:true, send:true, merchants, home_v: origem, cargo},
--   6 min/campo / world_speed. Entrega pelo process existente com teto
--   do Armazém do destino (excedente se perde) e comerciante libera ao
--   entregar (marcha done sai do merchants_used) — simplificação da 014,
--   sem perna de volta vazia.
-- * Outro jogador recebe notificação na saída. Idempotente: create or
--   replace + revoke/grant.

create or replace function public.market_send(p_village bigint,
  p_x int, p_y int, p_cargo jsonb)
returns jsonb language plpgsql security definer
set search_path = private, public as $$
declare uid uuid := auth.uid(); v record; tv record; lvl int; need int;
  dist numeric; arrive bigint; cargo int[]; total int; i int;
  speed numeric := (select world_speed from private.game_config where id = 1);
  sender_name text;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  if p_cargo is null or jsonb_typeof(p_cargo) <> 'array'
     or jsonb_array_length(p_cargo) <> 3 then
    raise exception 'carga inválida: [madeira, argila, ferro]'; end if;
  cargo := array[0,0,0]; total := 0;
  for i in 0..2 loop
    if jsonb_typeof(p_cargo->i) <> 'number'
       or (p_cargo->>i)::numeric <> floor((p_cargo->>i)::numeric)
       or (p_cargo->>i)::numeric < 0 then
      raise exception 'carga inválida: quantidades inteiras >= 0'; end if;
    cargo[i+1] := (p_cargo->>i)::int;
    total := total + cargo[i+1];
  end loop;
  if total <= 0 then raise exception 'escolha quanto enviar'; end if;
  select * into v from private.villages where id = p_village and owner = uid
    for update;
  if not found then raise exception 'aldeia inválida'; end if;
  select * into tv from private.villages where x = p_x and y = p_y;
  if not found or tv.owner is null then
    raise exception 'destino inválido: só aldeia de jogador recebe recursos';
  end if;
  if tv.id = v.id then
    raise exception 'não envie recursos para a própria aldeia de origem';
  end if;
  v.data := private.tick_data(v.data);
  lvl := coalesce((v.data->'b'->>'market')::int,0);
  if lvl < 1 then
    raise exception 'construa o Mercado primeiro (Torre 3 + Armazém 2)';
  end if;
  need := ceil(total / 1000.0)::int;
  if need > lvl - private.merchants_used(v.id) then
    raise exception 'comerciantes livres insuficientes: precisa %, tem %',
      need, greatest(0, lvl - private.merchants_used(v.id)); end if;
  for i in 0..2 loop
    if (v.data->'res'->>i)::numeric < cargo[i+1] then
      raise exception 'recursos insuficientes: %',
        (array['madeira','argila','ferro'])[i+1]; end if;
  end loop;
  v.data := jsonb_set(v.data, '{res}', to_jsonb(array[
    (v.data->'res'->>0)::numeric - cargo[1],
    (v.data->'res'->>1)::numeric - cargo[2],
    (v.data->'res'->>2)::numeric - cargo[3]]));
  update private.villages set data = v.data where id = v.id;
  dist := sqrt(power(tv.x-v.x,2)+power(tv.y-v.y,2));
  arrive := private.now_ms() + (dist * 6 * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, loot,
    depart_ms, arrive_ms, meta)
  values (uid, v.id, tv.id, 'return', '{}'::jsonb, to_jsonb(cargo),
    private.now_ms(), arrive,
    jsonb_build_object('trade', true, 'send', true,
      'merchants', need, 'home_v', v.id, 'cargo', to_jsonb(cargo)));
  if tv.owner is distinct from uid then
    select name into sender_name from private.players where user_id = uid;
    perform private.notify(tv.owner, 'market',
      '🧺 Recursos a caminho',
      coalesce(sender_name,'Um jogador') || ' (' || v.name || ' '
      || v.x || '|' || v.y || ') enviou ' || cargo[1] || ' madeira, '
      || cargo[2] || ' argila e ' || cargo[3] || ' ferro para '
      || tv.name || ' (' || tv.x || '|' || tv.y || '). Entrega em '
      || to_char(to_timestamp(arrive/1000.0) at time zone 'America/Belem',
                 'DD/MM HH24:MI') || '.');
  end if;
  return jsonb_build_object('ok', true, 'arrive_ms', arrive,
    'dist', round(dist,1), 'merchants', need,
    'to_name', tv.name, 'to_x', tv.x, 'to_y', tv.y);
end $$;
revoke all on function public.market_send(bigint,int,int,jsonb)
  from public, anon;
grant execute on function public.market_send(bigint,int,int,jsonb)
  to authenticated;
