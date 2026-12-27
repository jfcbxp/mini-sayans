-- Império Shinobi — migração 015: pacote social/gestão
-- 1) Clã completo: cargos leader/counselor/diplomat/recruiter/member com
--    permissões, descrição/tag/nome editáveis, transferir, sair, dissolver,
--    limite 25 (mantido).
--    Permissões: convidar = líder/conselheiro/recrutador;
--    expulsar = líder/conselheiro (nunca o líder);
--    diplomacia = líder/conselheiro/diplomata;
--    fórum (fixar/apagar post alheio) = líder/conselheiro;
--    editar descrição/tag/nome = líder/conselheiro;
--    mudar cargo, transferir liderança, dissolver = só líder.
-- 2) Diplomacia com cor no mapa: map_around expõe clan_tag + relation
--    (self/own_clan/ally/nap/enemy) pela diplomacia do MEU clã.
-- 3) Apoio estacionado de jogador: tropas de apoio NÃO somam mais na
--    aldeia; ficam em private.stationed_troops identificadas por dono e
--    aldeia de origem, defendem, morrem proporcional por unidade/frente,
--    sobreviventes continuam estacionados. Dono recolhe e defensor devolve
--    via support_recall (marcha return). Hokage apoiando idem (leader=true).
--    Apoio enviado antes da 015 já somado nas tropas da aldeia FICA como
--    está (não há como saber a origem) — documentado, sem migração.
--    População do apoio estacionado conta na aldeia de origem.
--    Na conquista, apoio estacionado de terceiros/antigo dono volta p/ origem.
-- 4) Rankings + OD: players.od_atk/od_def acumulam baixas causadas como
--    atacante / sofridas como defensor (inclui vs abandonada no ODA;
--    apoio estacionado morto conta p/ ODA do atacante). get_rankings()
--    traz jogadores, clãs e dominação (% das aldeias de jogadores).
-- 5) Perfil: player_profile(nome) — pontos, aldeias, clã, OD, desde quando.
-- 6) get_state ganha 'stationed' (apoio nas minhas aldeias + meu apoio fora)
--    e players[].clan_tag. Visão geral multi-aldeia é só cliente.
-- Base das funções substituídas: process_due_events/get_state/map_around/
-- pop_used da 014; clã/fórum da 011. ATENÇÃO plpgsql: IF com CASE usa
-- variável/parênteses.

-- ===== schema =====
alter table private.clans
  add column if not exists description text not null default ''
    check (char_length(description) <= 1000);
alter table private.players
  add column if not exists od_atk bigint not null default 0,
  add column if not exists od_def bigint not null default 0;
do $$
declare con text;
begin
  select conname into con from pg_constraint
   where conrelid = 'private.clan_members'::regclass
     and pg_get_constraintdef(oid) ilike '%role%leader%member%';
  if con is not null then
    execute 'alter table private.clan_members drop constraint ' || quote_ident(con);
  end if;
end $$;
alter table private.clan_members
  add constraint clan_members_role_check
  check (role in ('leader','counselor','diplomat','recruiter','member'));

create table if not exists private.stationed_troops(
  id bigint generated always as identity primary key,
  village_id bigint not null references private.villages(id) on delete cascade,
  owner uuid not null references private.players(user_id) on delete cascade,
  from_v bigint not null references private.villages(id) on delete cascade,
  troops jsonb not null default '{}'::jsonb,
  leader boolean not null default false,
  arrived_ms bigint not null default private.now_ms());
create index if not exists stationed_troops_village_idx
  on private.stationed_troops (village_id);
create index if not exists stationed_troops_owner_idx
  on private.stationed_troops (owner);
alter table private.stationed_troops enable row level security;
revoke all on private.stationed_troops from public, anon, authenticated;

-- ===== helpers de permissão =====
create or replace function private.clan_can(p_uid uuid, p_perm text)
returns boolean language sql stable security definer
set search_path = private, public as $$
  select case private.my_role(p_uid)
    when 'leader' then true
    when 'counselor' then p_perm in ('invite','kick','diplomacy','forum','edit')
    when 'diplomat' then p_perm in ('diplomacy')
    when 'recruiter' then p_perm in ('invite')
    else false end $$;
revoke all on function private.clan_can(uuid,text)
  from public, anon, authenticated;

-- ===== clã: convidar/expulsar/transferir/diplomacia com cargos =====
create or replace function public.clan_invite(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null then raise exception 'você não está num clã'; end if;
  if not private.clan_can(uid,'invite') then
    raise exception 'seu cargo não pode convidar (líder, conselheiro ou recrutador)'; end if;
  select user_id into target from private.players
   where lower(name) = lower(btrim(coalesce(p_player,'')));
  if target is null then raise exception 'jogador não encontrado'; end if;
  if private.my_clan(target) is not null then
    raise exception 'esse jogador já está num clã'; end if;
  if (select count(*) from private.clan_members where clan_id = cid) >= 25 then
    raise exception 'clã cheio (limite 25)'; end if;
  insert into private.clan_invites(clan_id, user_id, invited_by)
    values (cid, target, uid)
    on conflict (clan_id, user_id) do nothing;
  perform private.notify(target, 'clan_invite', 'Convite de clã',
    'Você foi convidado para o clã ' ||
    (select name || ' [' || tag || ']' from private.clans where id = cid) ||
    '. Veja na tela Clã.');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_kick(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid; target_role text;
begin
  cid := private.my_clan(uid);
  if cid is null or not private.clan_can(uid,'kick') then
    raise exception 'seu cargo não pode expulsar (líder ou conselheiro)'; end if;
  select p.user_id, m.role into target, target_role from private.players p
    join private.clan_members m on m.user_id = p.user_id and m.clan_id = cid
   where lower(p.name) = lower(btrim(coalesce(p_player,'')));
  if target is null then raise exception 'membro não encontrado'; end if;
  if target = uid then raise exception 'você não pode expulsar a si mesmo'; end if;
  if target_role = 'leader' then
    raise exception 'o líder não pode ser expulso'; end if;
  delete from private.clan_members where user_id = target;
  perform private.notify(target, 'clan_kick', 'Você saiu do clã',
    'Você foi expulso do clã ' ||
    (select name || ' [' || tag || ']' from private.clans where id = cid) || '.');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_transfer(p_player text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder transfere a liderança'; end if;
  select p.user_id into target from private.players p
    join private.clan_members m on m.user_id = p.user_id and m.clan_id = cid
   where lower(p.name) = lower(btrim(coalesce(p_player,'')));
  if target is null or target = uid then raise exception 'membro inválido'; end if;
  update private.clan_members set role = 'counselor' where user_id = uid;
  update private.clan_members set role = 'leader' where user_id = target;
  perform private.notify(target, 'clan_leader', 'Você é o novo líder do clã',
    'A liderança do clã ' ||
    (select name || ' [' || tag || ']' from private.clans where id = cid) ||
    ' foi transferida para você.');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_set_role(p_player text, p_role text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; target uuid;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder muda cargos'; end if;
  if coalesce(p_role,'') not in ('counselor','diplomat','recruiter','member') then
    raise exception 'cargo inválido (para líder, transfira a liderança)'; end if;
  select p.user_id into target from private.players p
    join private.clan_members m on m.user_id = p.user_id and m.clan_id = cid
   where lower(p.name) = lower(btrim(coalesce(p_player,'')));
  if target is null then raise exception 'membro não encontrado'; end if;
  if target = uid then
    raise exception 'o líder não muda o próprio cargo — transfira a liderança'; end if;
  update private.clan_members set role = p_role where user_id = target;
  perform private.notify(target, 'clan_role', 'Cargo no clã atualizado',
    'Seu cargo no clã agora é ' ||
    (case p_role when 'counselor' then 'Conselheiro'
                 when 'diplomat' then 'Diplomata'
                 when 'recruiter' then 'Recrutador'
                 else 'Membro' end) || '.');
  return jsonb_build_object('ok', true, 'role', p_role);
end $$;

create or replace function public.clan_edit(p_name text, p_tag text,
  p_description text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null or not private.clan_can(uid,'edit') then
    raise exception 'seu cargo não pode editar o clã (líder ou conselheiro)'; end if;
  if char_length(btrim(coalesce(p_name,''))) not between 2 and 32 then
    raise exception 'nome do clã deve ter 2 a 32 caracteres'; end if;
  if coalesce(p_tag,'') !~ '^[A-Za-z0-9]{2,6}$' then
    raise exception 'tag deve ter 2 a 6 letras/números'; end if;
  if char_length(coalesce(p_description,'')) > 1000 then
    raise exception 'descrição deve ter até 1000 caracteres'; end if;
  update private.clans
     set name = btrim(p_name), tag = upper(p_tag),
         description = coalesce(p_description,'')
   where id = cid;
  return jsonb_build_object('ok', true);
exception when unique_violation then
  raise exception 'já existe clã com esse nome ou tag';
end $$;

create or replace function public.clan_dissolve() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; member record;
begin
  cid := private.my_clan(uid);
  if cid is null or private.my_role(uid) <> 'leader' then
    raise exception 'só o líder dissolve o clã'; end if;
  for member in select user_id from private.clan_members
                 where clan_id = cid and user_id <> uid loop
    perform private.notify(member.user_id, 'clan_dissolve', 'Clã dissolvido',
      'O líder dissolveu o clã ' ||
      (select name || ' [' || tag || ']' from private.clans where id = cid) || '.');
  end loop;
  delete from private.clans where id = cid;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.clan_set_diplomacy(p_tag text, p_relation text)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null or not private.clan_can(uid,'diplomacy') then
    raise exception 'seu cargo não define diplomacia (líder, conselheiro ou diplomata)'; end if;
  if coalesce(p_tag,'') !~ '^[A-Za-z0-9]{2,6}$' then
    raise exception 'tag inválida'; end if;
  if exists (select 1 from private.clans
              where id = cid and tag = upper(p_tag)) then
    raise exception 'não defina diplomacia com o próprio clã'; end if;
  if p_relation = 'none' then
    delete from private.clan_diplomacy
     where clan_id = cid and other_tag = upper(p_tag);
  elsif p_relation in ('ally','nap','enemy') then
    insert into private.clan_diplomacy(clan_id, other_tag, relation)
      values (cid, upper(p_tag), p_relation)
      on conflict (clan_id, other_tag) do update set relation = excluded.relation;
  else raise exception 'relação inválida'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.get_clan() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  cid := private.my_clan(uid);
  return jsonb_build_object(
    'clan', (select to_jsonb(c) from private.clans c where c.id = cid),
    'my_role', private.my_role(uid),
    'permissions', jsonb_build_object(
      'invite', private.clan_can(uid,'invite'),
      'kick', private.clan_can(uid,'kick'),
      'diplomacy', private.clan_can(uid,'diplomacy'),
      'forum', private.clan_can(uid,'forum'),
      'edit', private.clan_can(uid,'edit'),
      'leader', private.my_role(uid) = 'leader'),
    'members', coalesce((select jsonb_agg(jsonb_build_object(
        'name', p.name, 'role', m.role, 'joined_ms', m.joined_ms,
        'villages', (select count(*) from private.villages v where v.owner = p.user_id),
        'points', coalesce((select sum(private.village_points(v.data))
                              from private.villages v where v.owner = p.user_id),0),
        'od_atk', p.od_atk, 'od_def', p.od_def,
        'village', (select v.name || ' ' || v.x || '|' || v.y
                      from private.villages v where v.owner = p.user_id
                     order by v.id limit 1))
        order by case m.role when 'leader' then 0 when 'counselor' then 1
                             when 'diplomat' then 2 when 'recruiter' then 3
                             else 4 end, p.name)
      from private.clan_members m join private.players p on p.user_id = m.user_id
     where m.clan_id = cid), '[]'::jsonb),
    'invites', coalesce((select jsonb_agg(jsonb_build_object(
        'id', i.id, 'clan_name', c.name, 'clan_tag', c.tag,
        'from', (select name from private.players where user_id = i.invited_by),
        'created_ms', i.created_ms) order by i.created_ms desc)
      from private.clan_invites i join private.clans c on c.id = i.clan_id
     where i.user_id = uid), '[]'::jsonb),
    'diplomacy', coalesce((select jsonb_agg(to_jsonb(d) order by d.other_tag)
      from private.clan_diplomacy d where d.clan_id = cid), '[]'::jsonb),
    'clans', coalesce((select jsonb_agg(jsonb_build_object(
        'name', c.name, 'tag', c.tag, 'description', c.description,
        'members', (select count(*) from private.clan_members m where m.clan_id = c.id),
        'points', coalesce((select sum(private.village_points(v.data))
          from private.villages v
          join private.clan_members m on m.user_id = v.owner
         where m.clan_id = c.id),0))
        order by c.name) from private.clans c), '[]'::jsonb));
end $$;

-- ===== fórum: moderação líder/conselheiro =====
create or replace function public.forum_topic_pin(p_topic bigint, p_pinned boolean)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint;
begin
  cid := private.my_clan(uid);
  if cid is null or not private.clan_can(uid,'forum') then
    raise exception 'só líder ou conselheiro fixa tópico'; end if;
  update private.forum_topics set pinned = coalesce(p_pinned,false)
   where id = p_topic and clan_id = cid;
  if not found then raise exception 'tópico inválido'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.forum_post_delete(p_post bigint) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); cid bigint; post record;
begin
  cid := private.my_clan(uid);
  select fp.*, t.clan_id into post from private.forum_posts fp
    join private.forum_topics t on t.id = fp.topic_id where fp.id = p_post;
  if not found or post.clan_id is distinct from cid then
    raise exception 'post inválido'; end if;
  if post.author <> uid and not private.clan_can(uid,'forum') then
    raise exception 'você só apaga os próprios posts (líder/conselheiro apaga qualquer um)'; end if;
  delete from private.forum_posts where id = p_post;
  return jsonb_build_object('ok', true);
end $$;

-- ===== recolher/devolver apoio estacionado =====
create or replace function public.support_recall(p_stationed bigint)
returns jsonb language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); st record; host record; origin record;
  dist numeric; spd numeric; arrive bigint;
  speed numeric := (select world_speed from private.game_config where id = 1);
  by_owner boolean;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select * into st from private.stationed_troops where id = p_stationed for update;
  if not found then raise exception 'apoio estacionado não encontrado'; end if;
  select * into host from private.villages where id = st.village_id;
  select * into origin from private.villages where id = st.from_v;
  by_owner := st.owner = uid;
  if not by_owner and host.owner is distinct from uid then
    raise exception 'só o dono das tropas recolhe, ou o dono da aldeia devolve'; end if;
  delete from private.stationed_troops where id = st.id;
  dist := sqrt(power(host.x - origin.x,2) + power(host.y - origin.y,2));
  select max((private.units()->key->>'spd')::numeric) into spd
    from jsonb_object_keys(st.troops) as key where (st.troops->>key)::int > 0;
  spd := coalesce(spd, 10);
  arrive := private.now_ms() + (dist * spd * 60000 / speed)::bigint;
  insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms,
                              arrive_ms, meta)
  values (st.owner, host.id, origin.id, 'return', st.troops,
          private.now_ms(), arrive,
          jsonb_build_object('leader', st.leader, 'stationed_return', true));
  if st.leader then
    update private.leaders set status = 'marching'
     where owner = st.owner and alive and status = 'supporting'
       and at_v = host.id;
  end if;
  if by_owner and host.owner is distinct from uid then
    perform private.notify(host.owner, 'support', 'Apoio recolhido',
      (select name from private.players where user_id = uid)
      || ' recolheu o apoio estacionado em ' || host.name || '.');
  elsif not by_owner then
    perform private.notify(st.owner, 'support', 'Apoio devolvido',
      'O dono de ' || host.name || ' devolveu seu apoio estacionado; '
      || 'as tropas estão voltando para ' || origin.name || '.');
  end if;
  return jsonb_build_object('ok', true, 'arrive_ms', arrive,
                            'by_owner', by_owner);
end $$;

-- ===== rankings + dominação + perfil =====
create or replace function public.get_rankings() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); owned int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  select count(*) into owned from private.villages where owner is not null;
  return jsonb_build_object(
    'world', jsonb_build_object(
      'player_villages', owned,
      'players', (select count(*) from private.players),
      'clans', (select count(*) from private.clans)),
    'players', coalesce((select jsonb_agg(row_to_json(r)::jsonb
        order by r.points desc, r.name)
      from (select p.name,
              (select c.tag from private.clan_members cm
                 join private.clans c on c.id = cm.clan_id
                where cm.user_id = p.user_id) as clan_tag,
              (select count(*) from private.villages v
                where v.owner = p.user_id) as villages,
              coalesce((select sum(private.village_points(v.data))
                          from private.villages v
                         where v.owner = p.user_id),0) as points,
              p.od_atk, p.od_def, (p.od_atk + p.od_def) as od_total,
              case when owned > 0 then round(100.0 *
                (select count(*) from private.villages v
                  where v.owner = p.user_id) / owned, 2) else 0 end
                as domination_pct,
              p.name = (select name from private.players where user_id = uid)
                as me
              from private.players p) r), '[]'::jsonb),
    'clans', coalesce((select jsonb_agg(row_to_json(r)::jsonb
        order by r.points desc, r.name)
      from (select c.name, c.tag, c.description,
              (select count(*) from private.clan_members m
                where m.clan_id = c.id) as members,
              (select count(*) from private.villages v
                 join private.clan_members m on m.user_id = v.owner
                where m.clan_id = c.id) as villages,
              coalesce((select sum(private.village_points(v.data))
                          from private.villages v
                          join private.clan_members m on m.user_id = v.owner
                         where m.clan_id = c.id),0) as points,
              coalesce((select sum(p.od_atk) from private.players p
                          join private.clan_members m on m.user_id = p.user_id
                         where m.clan_id = c.id),0) as od_atk,
              coalesce((select sum(p.od_def) from private.players p
                          join private.clan_members m on m.user_id = p.user_id
                         where m.clan_id = c.id),0) as od_def,
              case when owned > 0 then round(100.0 *
                (select count(*) from private.villages v
                   join private.clan_members m on m.user_id = v.owner
                  where m.clan_id = c.id) / owned, 2) else 0 end
                as domination_pct,
              c.id = private.my_clan(uid) as mine
              from private.clans c) r), '[]'::jsonb));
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
        'bonus', v.data->>'bonus') order by private.village_points(v.data) desc)
      from private.villages v where v.owner = target.user_id), '[]'::jsonb));
end $$;

-- ===== funções substituídas (base 014 + patches 015) =====
create or replace function private.pop_used(p_village bigint, d jsonb) returns int
language plpgsql stable as $$
declare total int := 0; k text; q jsonb; m record;
begin
  for k in select jsonb_object_keys(private.buildings()) loop
    total := total + coalesce((private.buildings()->k->>'pop')::int,0)
      * coalesce((d->'b'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'buildQ','[]'::jsonb)) loop
    if not coalesce((q->>'demolish')::boolean,false) then
      total := total + coalesce((private.buildings()->(q->>'b')->>'pop')::int,0);
    end if;
  end loop;
  for k in select jsonb_object_keys(private.units()) loop
    total := total + coalesce((private.units()->k->>'pop')::int,1)
      * coalesce((d->'troops'->>k)::int,0);
  end loop;
  for q in select value from jsonb_array_elements(coalesce(d->'trainQ','[]'::jsonb)) loop
    total := total + coalesce((private.units()->(q->>'unit')->>'pop')::int,1)
      * coalesce((q->>'left')::int,0);
  end loop;
  for m in select troops from private.marches
            where not done and owner is not null
              and ((from_v = p_village and kind in ('attack','support'))
                or (to_v = p_village and kind = 'return')) loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  -- apoio estacionado (015): continua ocupando população da origem
  for m in select troops from private.stationed_troops
            where from_v = p_village loop
    for k in select jsonb_object_keys(private.units()) loop
      total := total + coalesce((private.units()->k->>'pop')::int,1)
        * coalesce((m.troops->>k)::int,0);
    end loop;
  end loop;
  return total;
end $$;

create or replace function private.process_due_events() returns int
language plpgsql security definer set search_path = private, public as $$
declare m record; fv record; tv record; troops jsonb; k text;
  atk numeric; def numeric; win boolean; ratio numeric;
  atk_loss numeric; def_loss numeric; survivors jsonb; loot_cap numeric;
  loot numeric[]; total numeric; dist numeric; spd numeric; n int := 0;
  speed numeric := (select world_speed from private.game_config where id = 1);
  stationed jsonb; entry jsonb; support_total int; support_survivors int;
  support_homes int; own_total int; support_note text; linked_done boolean;
  surv_n int; sannin_note text := '';
  -- parâmetros reais da batalha p/ o motor top-down (migration 004)
  def_troops_before jsonb; battle jsonb; luck_f numeric; morale_f numeric; atk_pts numeric; def_pts numeric;
  atk_owner_name text; def_owner_name text;
  atk_leader private.leaders%rowtype; def_leader private.leaders%rowtype;
  atk_leader_fell boolean; def_leader_fell boolean; atk_leader_back boolean;
  atk_xp_gain int; def_xp_gain int; leader_note text;
  atk_total_n int; atk_surv_n int; def_surv_n int; fall_p numeric;
  -- conquista (012)
  old_owner uuid; emissary_n int; emissary_surv int;
  loyalty_before int; loyalty_drop int; loyalty_after int;
  conquered boolean; loyalty_note text; home_v2 bigint; sup record;
  battle_survivors jsonb;
  -- combate 013: frentes tai/nin/gen, elemento, noite, esconderijo, ao vivo
  a_f numeric[]; d_raw numeric[]; d_f numeric[]; share_f numeric[];
  alf numeric[]; dlf numeric[]; fi int; unit_loss numeric; wsum numeric;
  atk_elem text; def_elem text; elem_f numeric; night boolean;
  hide_prot numeric; lootable numeric[]; combat_note text; fronts_json jsonb;
  live_atk_mult numeric[]; live_def_mult numeric; live_note text;
  live_orders_json jsonb; has_focus boolean; has_tecnica boolean;
  has_barreira boolean; has_emboscada boolean; has_evacuar boolean;
  retreat boolean; ord record; mult_w numeric; sannin_from text;
  -- social/gestão 015: apoio estacionado de jogador + OD
  pst record; pstationed_total int; pstationed_survivors int;
  stationed_before jsonb; def_all_surv jsonb; st_surv jsonb;
  od_atk_gain int; od_def_gain int; sup_leader record;
begin
  perform private.market_tick();
  perform private.leader_tick();
  for m in select * from private.marches
            where not done and arrive_ms <= private.now_ms()
            order by arrive_ms, id for update skip locked loop
    update private.marches set done = true where id = m.id;
    select * into fv from private.villages where id = m.from_v for update;
    select * into tv from private.villages where id = m.to_v for update;
    fv.data := private.tick_data(fv.data); tv.data := private.tick_data(tv.data);
    if fv.owner is null then fv.data := jsonb_set(fv.data,'{trainQ}','[]'::jsonb); end if;
    if tv.owner is null then tv.data := jsonb_set(tv.data,'{trainQ}','[]'::jsonb); end if;
    troops := m.troops;
    if m.kind = 'return' then
      for k in select jsonb_object_keys(troops) loop
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(coalesce((tv.data->'troops'->>k)::int,0) + (troops->>k)::int));
      end loop;
      tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>0)::numeric + coalesce((m.loot->>0)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>1)::numeric + coalesce((m.loot->>1)::numeric,0)),
        least(private.cap((tv.data->'b'->>'warehouse')::int), (tv.data->'res'->>2)::numeric + coalesce((m.loot->>2)::numeric,0))]));
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'home', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
      end if;
    elsif m.kind = 'spy' then
      -- Espionagem estilo TW: só ANBU defensor mata ANBU; defensor com o dobro
      -- anula (todos morrem, sem relatório); moral/noite/sorte não afetam.
      -- Sobreviventes: >=1 tropas; >=50% recursos; >=70% construções; >90% tropas fora.
      declare atk_anbu int := coalesce((troops->>'anbu')::int,0);
        def_anbu int := coalesce((tv.data->'troops'->>'anbu')::int,0);
        surv int; frac numeric; intel text; away text;
      begin
        if def_anbu >= 2 * atk_anbu and def_anbu > 0 then surv := 0;
        elsif def_anbu = 0 then surv := atk_anbu;
        else surv := greatest(0, floor(atk_anbu *
          (1 - power(def_anbu::numeric / (2 * atk_anbu), 1.5)))::int);
        end if;
        frac := case when atk_anbu > 0 then surv::numeric / atk_anbu else 0 end;
        if surv = 0 then
          perform private.report(m.owner, 'ANBU capturado',
            'Seus ' || atk_anbu || ' ANBU foram pegos espionando ' || tv.name
            || ' (' || tv.x || '|' || tv.y || ') e nenhum voltou. Sem relatório.');
          if tv.owner is not null then
            perform private.report(tv.owner, 'Espião capturado',
              'Seus ANBU capturaram ' || atk_anbu || ' espião(ões) de ' || fv.name
              || ' (' || fv.x || '|' || fv.y || ').');
          end if;
        else
          intel := tv.name || ' (' || tv.x || '|' || tv.y || ')'
            || coalesce(' ' || private.bonus_label(tv.data->>'bonus'), '')
            || ' — Tropas em casa: ' || (tv.data->'troops')::text
            || coalesce((select ' · Apoio estacionado: ' ||
                   string_agg(coalesce((select name from private.players
                                          where user_id = st.owner),'?')
                              || ' ' || st.troops::text
                              || case when st.leader then ' +HOKAGE' else '' end,
                              '; ')
                   from private.stationed_troops st
                  where st.village_id = tv.id), '');
          if frac >= 0.50 then
            intel := intel || ' · Recursos: ' || (tv.data->'res')::text; end if;
          if frac >= 0.70 then
            intel := intel || ' · Construções: ' || (tv.data->'b')::text; end if;
          if frac > 0.90 then
            select coalesce(string_agg(mm.kind || ' ' || mm.troops::text
              || ' chega ' || to_char(to_timestamp(mm.arrive_ms/1000.0),'DD/MM HH24:MI'), '; '),
              'nenhuma') into away
              from private.marches mm
             where not mm.done and (mm.from_v = tv.id or mm.to_v = tv.id);
            intel := intel || ' · Tropas fora/marchas: ' || away; end if;
          perform private.report(m.owner, 'Relatório de espionagem',
            intel || '. ANBU: ' || surv || '/' || atk_anbu
            || ' sobreviveram. Sem dano causado.');
          if surv < atk_anbu and tv.owner is not null then
            perform private.report(tv.owner, 'Espionagem detectada',
              'Seus ANBU mataram ' || (atk_anbu - surv) || ' espião(ões) de '
              || fv.name || ' (' || fv.x || '|' || fv.y || '), mas alguns escaparam.');
          end if;
          dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms)
          values (m.owner, m.to_v, m.from_v, 'return',
            jsonb_build_object('anbu', surv), private.now_ms(),
            private.now_ms() + (dist * 9 * 60000 / speed)::bigint);
        end if;
      end;
    elsif m.kind = 'support' and coalesce((m.meta->>'abandoned_support')::boolean,false) then
      select done into linked_done from private.marches
       where id = (m.meta->>'linked_march')::bigint;
      if linked_done is distinct from false then
        -- ataque ligado já resolveu: apoio volta direto para casa
        dist := sqrt(power(tv.x - fv.x,2) + power(tv.y - fv.y,2));
        insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
        values (null, m.to_v, m.from_v, 'return', troops, private.now_ms(),
          private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
          jsonb_build_object('abandoned_support_return', true));
      else
        stationed := coalesce(tv.data->'stationed_support','[]'::jsonb)
          || jsonb_build_array(jsonb_build_object(
            'from_v', m.from_v, 'from_x', fv.x, 'from_y', fv.y,
            'troops', troops, 'linked_march', (m.meta->>'linked_march')::bigint,
            'arrive_ms', m.arrive_ms));
        tv.data := jsonb_set(tv.data, '{stationed_support}', stationed);
      end if;
    elsif m.kind = 'support' then
      -- 015: apoio de jogador fica ESTACIONADO e identificado por origem
      -- (dono + aldeia de origem), não soma nas tropas da aldeia.
      -- Tropas que já tinham sido somadas antes da 015 ficam como estão.
      select * into pst from private.stationed_troops
       where village_id = tv.id and owner = m.owner and from_v = m.from_v
         and leader = coalesce((m.meta->>'leader')::boolean,false)
       for update;
      if found then
        st_surv := pst.troops;
        for k in select jsonb_object_keys(troops) loop
          st_surv := jsonb_set(st_surv, array[k],
            to_jsonb(coalesce((st_surv->>k)::int,0) + (troops->>k)::int));
        end loop;
        update private.stationed_troops set troops = st_surv where id = pst.id;
      else
        insert into private.stationed_troops(village_id, owner, from_v, troops, leader)
        values (tv.id, m.owner, m.from_v, troops,
                coalesce((m.meta->>'leader')::boolean,false));
      end if;
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        update private.leaders set status = 'supporting', at_v = m.to_v
         where owner = m.owner and alive and status = 'marching';
        perform private.report(tv.owner, 'Apoio chegou',
          'Reforços de ' || fv.name || ' (' || fv.x || '|' || fv.y
          || ') estacionaram em ' || tv.name || ' com o HOKAGE '
          || coalesce((select name || ' (' || private.leader_title(ordinal) || ')'
                         from private.leaders where owner = m.owner and alive), '')
          || ' apoiando a aldeia.');
        if tv.owner is distinct from m.owner then
          perform private.report(m.owner, 'HOKAGE em apoio',
            'Seu HOKAGE chegou a ' || tv.name || ' (' || tv.x || '|' || tv.y
            || ') e está apoiando a aldeia. Recolha na tela Aldeia ou com leader_recall.');
        end if;
      else
        perform private.report(tv.owner, 'Apoio chegou',
          'Reforços de ' || fv.name || ' (' || fv.x || '|' || fv.y
          || ') estacionaram em ' || tv.name || ': ' || troops::text || '.');
        if tv.owner is distinct from m.owner then
          perform private.report(m.owner, 'Apoio estacionado',
            'Suas tropas de ' || fv.name || ' estacionaram em ' || tv.name
            || ' (' || tv.x || '|' || tv.y || '). Recolha quando quiser na tela Aldeia.');
        end if;
      end if;
    else
      stationed := coalesce(tv.data->'stationed_support','[]'::jsonb);
      support_total := coalesce((select sum(coalesce((s->'troops'->>'genin')::int,0))
        from jsonb_array_elements(stationed) s),0);
      support_homes := jsonb_array_length(stationed);
      own_total := coalesce((select sum(value::int) from jsonb_each_text(tv.data->'troops')),0);
      stationed_before := coalesce((select jsonb_object_agg(key, tot)
        from (select e.key, sum(e.value::int) as tot
                from private.stationed_troops st, jsonb_each_text(st.troops) e
               where st.village_id = tv.id group by e.key) s), '{}'::jsonb);
      pstationed_total := coalesce((select sum(value::int)
        from jsonb_each_text(stationed_before)),0);
      pstationed_survivors := 0;
      atk_leader := null; def_leader := null;
      atk_leader_fell := false; def_leader_fell := false; atk_leader_back := false;
      atk_xp_gain := 0; def_xp_gain := 0; leader_note := '';
      old_owner := tv.owner; conquered := false; loyalty_note := '';
      loyalty_before := null; loyalty_drop := null; loyalty_after := null;
      emissary_n := coalesce((troops->>'emissario')::int,0); emissary_surv := 0;
      if m.owner is not null and coalesce((m.meta->>'leader')::boolean,false) then
        select * into atk_leader from private.leaders
         where owner = m.owner and alive and status = 'marching' for update;
      end if;
      -- defende o HOKAGE vivo de maior nível presente na aldeia alvo
      -- (em casa ou apoiando), desde que não seja o do atacante
      select * into def_leader from private.leaders
       where alive and status in ('home','supporting') and at_v = tv.id
         and owner is distinct from m.owner
       order by level desc, ordinal limit 1 for update;
      -- ===== COMBATE 3 FRENTES (013) =====
      -- Atacante luta na frente da especialidade (Genin/Chunin taijutsu,
      -- Jonin a sua, Sannin/Emissário/ANBU dividem pelas 3). Defensor
      -- defende todas: plena na própria, Jonin 40% fora, Genin/Chunin
      -- 30% fora do taijutsu, Sannin/Emissário 100%, ANBU 40%.
      -- Defesa dividida proporcional à composição do ataque (fóruns):
      -- D_f = share_f * D_raw_f; perdas por frente (perd/venc)^1.5.
      a_f := array[0,0,0]::numeric[]; d_raw := array[0,0,0]::numeric[];
      d_f := array[0,0,0]::numeric[]; share_f := array[0,0,0]::numeric[];
      alf := array[0,0,0]::numeric[]; dlf := array[0,0,0]::numeric[];
      for k in select jsonb_object_keys(troops) loop
        fi := private.unit_front(k);
        if fi = 0 then
          for i in 1..3 loop
            a_f[i] := a_f[i] + coalesce((private.units()->k->>'atk')::numeric,0)
              * (troops->>k)::int / 3.0;
          end loop;
        else
          a_f[fi] := a_f[fi] + coalesce((private.units()->k->>'atk')::numeric,0)
            * (troops->>k)::int;
        end if;
      end loop;
      if atk_leader.owner is not null then
        for i in 1..3 loop
          a_f[i] := a_f[i] * (1 + private.leader_buff(atk_leader, 'attack'))
            + private.leader_power(atk_leader, 'attack') * case
                when atk_leader.specialty in ('barreira','invocacao') then 0.7
                when (atk_leader.specialty = 'taijutsu' and i = 1)
                  or (atk_leader.specialty = 'ninjutsu' and i = 2)
                  or (atk_leader.specialty = 'genjutsu' and i = 3) then 1.0
                else 0.4 end;
        end loop;
      end if;
      for i in 1..3 loop
        d_raw[i] := 20 + 50 * coalesce((tv.data->'b'->>'wall')::int,0);
      end loop;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        for i in 1..3 loop
          d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10)
            * (tv.data->'troops'->>k)::int * private.def_factor(k, i);
        end loop;
      end loop;
      for k in select jsonb_object_keys(stationed_before) loop
        for i in 1..3 loop
          d_raw[i] := d_raw[i] + coalesce((private.units()->k->>'def')::numeric,10)
            * (stationed_before->>k)::int * private.def_factor(k, i);
        end loop;
      end loop;
      for i in 1..3 loop
        d_raw[i] := d_raw[i] + 25 * support_total * private.def_factor('genin', i);
      end loop;
      if def_leader.owner is not null then
        for i in 1..3 loop
          d_raw[i] := d_raw[i] * (1 + private.leader_buff(def_leader, 'defense'))
            + private.leader_power(def_leader, 'defense') * case
                when def_leader.specialty in ('barreira','invocacao') then 0.7
                when (def_leader.specialty = 'taijutsu' and i = 1)
                  or (def_leader.specialty = 'ninjutsu' and i = 2)
                  or (def_leader.specialty = 'genjutsu' and i = 3) then 1.0
                else 0.4 end;
        end loop;
      end if;
      -- elemento da aldeia: ciclo fogo>vento>raio>terra>água>fogo, ±5%
      atk_elem := private.village_element(fv.data, fv.x, fv.y);
      def_elem := private.village_element(tv.data, tv.x, tv.y);
      elem_f := private.element_factor(atk_elem, def_elem);
      if elem_f < 1 and coalesce((troops->>'sannin')::int,0) > 0 then
        elem_f := 1; -- Sannin tem todos os elementos: ignora desvantagem
      end if;
      -- bônus noturno: chegada 00:00-08:00 (America/Belem), defesa +100%,
      -- só aldeia de jogador (abandonada não, espionagem não passa aqui)
      night := tv.owner is not null
        and extract(hour from to_timestamp(m.arrive_ms/1000.0)
                    at time zone 'America/Belem') < 8;
      -- ordens ao vivo (só jogador x jogador; offline = postura padrão)
      live_atk_mult := array[1,1,1]::numeric[]; live_def_mult := 1;
      has_focus := false; has_tecnica := false; has_barreira := false;
      has_emboscada := false; has_evacuar := false; retreat := false;
      live_note := ''; live_orders_json := '[]'::jsonb;
      for ord in select * from private.live_orders
                  where march_id = m.id order by side, phase loop
        live_orders_json := live_orders_json || jsonb_build_array(
          jsonb_build_object('side', ord.side, 'phase', ord.phase,
                             'action', ord.action));
        if ord.action = 'foco_tai' then
          live_atk_mult[1] := live_atk_mult[1] + 0.10; has_focus := true;
        elsif ord.action = 'foco_nin' then
          live_atk_mult[2] := live_atk_mult[2] + 0.10; has_focus := true;
        elsif ord.action = 'foco_gen' then
          live_atk_mult[3] := live_atk_mult[3] + 0.10; has_focus := true;
        elsif ord.action = 'tecnica' then has_tecnica := true;
        elsif ord.action = 'recuar' then retreat := true;
        elsif ord.action = 'barreira' then has_barreira := true;
        elsif ord.action = 'reforcar' then live_def_mult := live_def_mult + 0.20;
        elsif ord.action = 'emboscada' then has_emboscada := true;
        elsif ord.action = 'evacuar' then has_evacuar := true;
        end if;
      end loop;
      if has_tecnica and not has_barreira then
        live_atk_mult[2] := live_atk_mult[2] + 0.15;
      end if;
      -- teto total ±15% no poder (foco/técnica/reforço)
      atk := a_f[1] + a_f[2] + a_f[3];
      if atk > 0 then
        mult_w := (a_f[1]*live_atk_mult[1] + a_f[2]*live_atk_mult[2]
                   + a_f[3]*live_atk_mult[3]) / atk;
        if mult_w > 1.15 then
          for i in 1..3 loop
            live_atk_mult[i] := 1 + (live_atk_mult[i] - 1) * 0.15 / (mult_w - 1);
          end loop;
        end if;
      end if;
      live_def_mult := least(1.15, live_def_mult);
      for i in 1..3 loop a_f[i] := a_f[i] * live_atk_mult[i]; end loop;
      def_troops_before := coalesce((select jsonb_object_agg(key, tot)
        from (select e.key, sum(e.value::int) as tot
                from (select tv.data->'troops' as t
                      union all select stationed_before) u,
                     jsonb_each_text(u.t) e group by e.key) s), '{}'::jsonb);
      luck_f := 0.75 + random() * 0.5;
      if tv.owner is null or tv.owner = m.owner then morale_f := 1;
      else
        select coalesce(sum(private.village_points(vv.data)),0) into atk_pts
          from private.villages vv where vv.owner = m.owner;
        def_pts := private.village_points(tv.data);
        morale_f := least(1, greatest(0.30, 3 * def_pts / greatest(1,atk_pts) + 0.3));
      end if;
      for i in 1..3 loop
        a_f[i] := a_f[i] * luck_f * morale_f * elem_f;
        d_raw[i] := d_raw[i] * power(1.037, coalesce((tv.data->'b'->>'wall')::int,0))
          * live_def_mult * case when night then 2 else 1 end;
      end loop;
      atk := a_f[1] + a_f[2] + a_f[3];
      for i in 1..3 loop
        share_f[i] := case when atk > 0 then a_f[i] / atk else 0 end;
        d_f[i] := share_f[i] * d_raw[i];
      end loop;
      def := d_f[1] + d_f[2] + d_f[3];
      win := atk > def and not retreat;
      for i in 1..3 loop
        if a_f[i] <= 0 then alf[i] := 0; dlf[i] := 0;
        elsif a_f[i] > d_f[i] then
          alf[i] := power(d_f[i] / a_f[i], 1.5); dlf[i] := 1;
        else
          alf[i] := 1; dlf[i] := power(a_f[i] / nullif(d_f[i],0), 1.5);
        end if;
        if has_emboscada and has_focus then
          alf[i] := least(1, alf[i] * 1.25);
        end if;
        if retreat then alf[i] := alf[i] * 0.5; dlf[i] := dlf[i] * 0.5; end if;
      end loop;
      atk_loss := share_f[1]*alf[1] + share_f[2]*alf[2] + share_f[3]*alf[3];
      def_loss := share_f[1]*dlf[1] + share_f[2]*dlf[2] + share_f[3]*dlf[3];
      survivors := '{}'::jsonb; loot_cap := 0;
      for k in select jsonb_object_keys(troops) loop
        fi := private.unit_front(k);
        unit_loss := case when fi = 0
          then (alf[1] + alf[2] + alf[3]) / 3.0 else alf[fi] end;
        survivors := jsonb_set(survivors, array[k],
          to_jsonb(floor((troops->>k)::int * (1 - unit_loss))::int));
        loot_cap := loot_cap + floor((troops->>k)::int * (1 - unit_loss))
          * coalesce((private.units()->k->>'loot')::numeric,0);
      end loop;
      if emissary_n > 0 then
        survivors := jsonb_set(survivors, '{emissario}',
          to_jsonb(case when win and atk_loss <= 0.5 then 1 else 0 end));
      end if;
      for k in select jsonb_object_keys(tv.data->'troops') loop
        wsum := share_f[1]*private.def_factor(k,1)
              + share_f[2]*private.def_factor(k,2)
              + share_f[3]*private.def_factor(k,3);
        unit_loss := case when wsum > 0 then
          (share_f[1]*private.def_factor(k,1)*dlf[1]
           + share_f[2]*private.def_factor(k,2)*dlf[2]
           + share_f[3]*private.def_factor(k,3)*dlf[3]) / wsum
          else def_loss end;
        tv.data := jsonb_set(tv.data, array['troops',k],
          to_jsonb(floor((tv.data->'troops'->>k)::int * (1 - unit_loss))::int));
      end loop;
      for pst in select * from private.stationed_troops
                  where village_id = tv.id for update loop
        st_surv := '{}'::jsonb;
        for k in select jsonb_object_keys(pst.troops) loop
          wsum := share_f[1]*private.def_factor(k,1)
                + share_f[2]*private.def_factor(k,2)
                + share_f[3]*private.def_factor(k,3);
          unit_loss := case when wsum > 0 then
            (share_f[1]*private.def_factor(k,1)*dlf[1]
             + share_f[2]*private.def_factor(k,2)*dlf[2]
             + share_f[3]*private.def_factor(k,3)*dlf[3]) / wsum
            else def_loss end;
          surv_n := floor((pst.troops->>k)::int * (1 - unit_loss))::int;
          if surv_n > 0 then
            st_surv := jsonb_set(st_surv, array[k], to_jsonb(surv_n));
          end if;
          pstationed_survivors := pstationed_survivors + surv_n;
        end loop;
        if st_surv = '{}'::jsonb and not pst.leader then
          delete from private.stationed_troops where id = pst.id;
        else
          update private.stationed_troops set troops = st_surv where id = pst.id;
        end if;
        if pst.owner is distinct from old_owner
           and pst.owner is distinct from m.owner then
          perform private.report(pst.owner, 'Apoio em batalha',
            'Seu apoio estacionado em ' || tv.name || ' (' || tv.x || '|' || tv.y
            || ') lutou: ' || pst.troops::text || ' → ' || st_surv::text
            || ' sobrevivente(s), que continuam estacionados.');
        end if;
      end loop;
      def_all_surv := coalesce((select jsonb_object_agg(key, tot)
        from (select e.key, sum(e.value::int) as tot
                from (select tv.data->'troops' as t
                      union all
                      select coalesce((select jsonb_object_agg(key2, tot2)
                        from (select e2.key as key2, sum(e2.value::int) as tot2
                                from private.stationed_troops st2,
                                     jsonb_each_text(st2.troops) e2
                               where st2.village_id = tv.id
                               group by e2.key) s2), '{}'::jsonb)) u,
                     jsonb_each_text(u.t) e group by e.key) s), '{}'::jsonb);
      support_survivors := 0;
      wsum := share_f[1]*private.def_factor('genin',1)
            + share_f[2]*private.def_factor('genin',2)
            + share_f[3]*private.def_factor('genin',3);
      unit_loss := case when wsum > 0 then
        (share_f[1]*private.def_factor('genin',1)*dlf[1]
         + share_f[2]*private.def_factor('genin',2)*dlf[2]
         + share_f[3]*private.def_factor('genin',3)*dlf[3]) / wsum
        else def_loss end;
      for entry in select value from jsonb_array_elements(stationed) loop
        surv_n := floor(coalesce((entry->'troops'->>'genin')::int,0) * (1 - unit_loss))::int;
        support_survivors := support_survivors + surv_n;
        if surv_n > 0 then
          dist := sqrt(power(tv.x - (entry->>'from_x')::int,2)
                     + power(tv.y - (entry->>'from_y')::int,2));
          insert into private.marches(owner, from_v, to_v, kind, troops, depart_ms, arrive_ms, meta)
          values (null, tv.id, (entry->>'from_v')::bigint, 'return',
            jsonb_build_object('genin', surv_n), private.now_ms(),
            private.now_ms() + (dist * 18 * 60000 / speed)::bigint,
            jsonb_build_object('abandoned_support_return', true));
        end if;
      end loop;
      tv.data := jsonb_set(tv.data, '{stationed_support}', '[]'::jsonb);
      fronts_json := jsonb_build_object(
        'tai', jsonb_build_object('atk', round(a_f[1]), 'def', round(d_f[1]),
          'atk_loss', round(alf[1],3), 'def_loss', round(dlf[1],3)),
        'nin', jsonb_build_object('atk', round(a_f[2]), 'def', round(d_f[2]),
          'atk_loss', round(alf[2],3), 'def_loss', round(dlf[2],3)),
        'gen', jsonb_build_object('atk', round(a_f[3]), 'def', round(d_f[3]),
          'atk_loss', round(alf[3],3), 'def_loss', round(dlf[3],3)));
      combat_note := ' Frentes — Taijutsu ' || round(a_f[1]) || '×' || round(d_f[1])
        || ', Ninjutsu ' || round(a_f[2]) || '×' || round(d_f[2])
        || ', Genjutsu ' || round(a_f[3]) || '×' || round(d_f[3]) || '.'
        || ' Elemento ' || atk_elem || ' × ' || def_elem
        || case when elem_f > 1 then ' (vantagem +5%)'
                when elem_f < 1 then ' (desvantagem −5%)' else '' end || '.'
        || case when night then ' 🌙 Bônus noturno: defesa +100%.' else '' end
        || coalesce(' Aldeia ' || private.bonus_label(tv.data->>'bonus') || '.', '');
      if jsonb_array_length(live_orders_json) > 0 then
        live_note := ' ⚔️ Ordens ao vivo: ' || (
          select string_agg((o->>'side') || ' f' || (o->>'phase') || ' '
                            || (o->>'action'), ', ')
            from jsonb_array_elements(live_orders_json) o) || '.'
          || case when has_tecnica and has_barreira
               then ' Barreira de chakra anulou a técnica elemental.' else '' end
          || case when has_emboscada and has_focus
               then ' Emboscada pegou o foco: perdas do atacante +25%.' else '' end
          || case when has_evacuar then ' Recursos evacuados: saque −65%.' else '' end
          || case when retreat then ' Atacante recuou: sem saque/conquista, perdas pela metade.' else '' end;
      end if;
      -- HOKAGE: XP por baixas inimigas (teto 100/batalha), chance de cair
      -- proporcional à perda do próprio lado (teto 60%, velocidade reduz
      -- até 30% relativo, olho_campo -15% relativo). Morte é PERMANENTE.
      atk_total_n := (select coalesce(sum(value::int),0) from jsonb_each_text(troops));
      atk_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(survivors));
      def_surv_n := (select coalesce(sum(value::int),0) from jsonb_each_text(tv.data->'troops'));
      od_atk_gain := greatest(0, (own_total - def_surv_n)
        + (support_total - support_survivors)
        + (pstationed_total - pstationed_survivors));
      od_def_gain := greatest(0, atk_total_n - atk_surv_n);
      if m.owner is not null then
        update private.players set od_atk = od_atk + od_atk_gain
         where user_id = m.owner;
      end if;
      if old_owner is not null then
        update private.players set od_def = od_def + od_def_gain
         where user_id = old_owner;
      end if;
      if atk_leader.owner is not null then
        atk_xp_gain := least(100, greatest(0,
          own_total + support_total + pstationed_total
          - def_surv_n - support_survivors - pstationed_survivors));
        atk_leader.level := private.leader_grant_xp(
          atk_leader.owner, atk_leader.ordinal, atk_xp_gain);
        atk_leader.xp := atk_leader.xp + atk_xp_gain;
        fall_p := least(0.60, 0.65 * atk_loss)
          * (1 - least(0.30, 0.03 * coalesce((atk_leader.attrs->>'velocidade')::int,0)))
          * case when atk_leader.relic = 'olho_campo' then 0.85 else 1 end;
        atk_leader_fell := random() < fall_p;
        if atk_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu atacando ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal)
            || ') caiu em batalha — morte permanente, o nome entra para a linhagem.';
        else
          atk_leader_back := true;
          update private.leaders set at_v = tv.id
           where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
          loot_cap := loot_cap + 100; -- o próprio HOKAGE carrega saque
          leader_note := leader_note || ' HOKAGE ' || atk_leader.name || ' ('
            || private.leader_title(atk_leader.ordinal) || ') liderou o ataque, sobreviveu e ganhou '
            || atk_xp_gain || ' XP.';
        end if;
      end if;
      if def_leader.owner is not null then
        def_xp_gain := least(100, greatest(0, atk_total_n - atk_surv_n));
        def_leader.level := private.leader_grant_xp(
          def_leader.owner, def_leader.ordinal, def_xp_gain);
        def_leader.xp := def_leader.xp + def_xp_gain;
        fall_p := least(0.60, 0.65 * def_loss)
          * (1 - least(0.30, 0.03 * coalesce((def_leader.attrs->>'velocidade')::int,0)))
          * case when def_leader.relic = 'olho_campo' then 0.85 else 1 end;
        def_leader_fell := random() < fall_p;
        if def_leader_fell then
          update private.leaders set alive = false, status = 'dead',
            died_ms = private.now_ms(),
            cause = 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y || ')'
           where owner = def_leader.owner and ordinal = def_leader.ordinal;
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal)
            || ') caiu defendendo a aldeia — morte permanente, o nome entra para a linhagem.';
        else
          leader_note := leader_note || ' HOKAGE ' || def_leader.name || ' ('
            || private.leader_title(def_leader.ordinal) || ') defendeu a aldeia, sobreviveu e ganhou '
            || def_xp_gain || ' XP.';
        end if;
      end if;
      loot := array[0,0,0]::numeric[];
      hide_prot := private.hideout_protect(
        coalesce((tv.data->'b'->>'hideout')::int,0));
      if win then
        lootable := array[
          greatest(0, (tv.data->'res'->>0)::numeric - hide_prot),
          greatest(0, (tv.data->'res'->>1)::numeric - hide_prot),
          greatest(0, (tv.data->'res'->>2)::numeric - hide_prot)];
        total := greatest(1, lootable[1] + lootable[2] + lootable[3]);
        for i in 1..3 loop
          loot[i] := least(lootable[i],
                            floor(loot_cap * lootable[i] / total));
          if has_evacuar then loot[i] := floor(loot[i] * 0.35); end if;
        end loop;
        if hide_prot > 0 then
          combat_note := combat_note || ' 🕳️ Esconderijo protegeu '
            || hide_prot || ' de cada recurso.';
        end if;
        tv.data := jsonb_set(tv.data, '{res}', to_jsonb(array[
          (tv.data->'res'->>0)::numeric - loot[1],
          (tv.data->'res'->>1)::numeric - loot[2],
          (tv.data->'res'->>2)::numeric - loot[3]]));
      end if;
      -- ===== LEALDADE / CONQUISTA (012) =====
      -- Emissário sobrevivente em vitória derruba a lealdade 20–35
      -- (determinístico pela marcha: mesmo resultado se reprocessar);
      -- HOKAGE atacante com Cetro do Emissário: queda mínima 30.
      -- Lealdade <= 0: conquista. Emissário é consumido (fica na aldeia);
      -- tropas sobreviventes viram guarnição e NÃO voltam; saque não
      -- volta; HOKAGE atacante fica apoiando a aldeia conquistada.
      battle_survivors := survivors;
      emissary_surv := coalesce((survivors->>'emissario')::int,0);
      if win and emissary_surv > 0 and old_owner is distinct from m.owner then
        loyalty_before := floor(coalesce((tv.data->>'loyalty')::numeric,100))::int;
        loyalty_drop := 20 + (abs(hashtextextended(
          'loyalty:' || m.id::text || ':' || m.arrive_ms::text, 12)) % 16)::int;
        if atk_leader.owner is not null and atk_leader.relic = 'cetro_emissario'
           and not atk_leader_fell then
          loyalty_drop := greatest(30, loyalty_drop);
        end if;
        loyalty_after := loyalty_before - loyalty_drop;
        -- emissário consumido nos dois casos (caiu a lealdade ou conquistou)
        survivors := jsonb_set(survivors, '{emissario}', to_jsonb(0));
        if loyalty_after <= 0 then
          conquered := true;
          loyalty_after := 25;
          tv.data := jsonb_set(tv.data, '{loyalty}', to_jsonb(25));
          -- guarnição: sobreviventes ficam na aldeia conquistada
          for k in select jsonb_object_keys(survivors) loop
            if (survivors->>k)::int > 0 then
              tv.data := jsonb_set(tv.data, array['troops',k],
                to_jsonb(coalesce((tv.data->'troops'->>k)::int,0)
                         + (survivors->>k)::int));
            end if;
          end loop;
          survivors := '{}'::jsonb;
          loot := array[0,0,0]::numeric[];  -- saque não volta
          tv.data := jsonb_set(tv.data, '{trainQ}', '[]'::jsonb);
          tv.data := jsonb_set(tv.data, '{stationed_support}', '[]'::jsonb);
          -- apoio estacionado de terceiros/antigo dono: volta para a origem
          for pst in select * from private.stationed_troops
                      where village_id = tv.id
                        and owner is distinct from m.owner for update loop
            delete from private.stationed_troops where id = pst.id;
            dist := sqrt(power(tv.x - (select x from private.villages where id = pst.from_v),2)
                       + power(tv.y - (select y from private.villages where id = pst.from_v),2));
            select max((private.units()->key->>'spd')::numeric) into spd
              from jsonb_object_keys(pst.troops) as key
             where (pst.troops->>key)::int > 0;
            insert into private.marches(owner, from_v, to_v, kind, troops,
                                        depart_ms, arrive_ms, meta)
            values (pst.owner, tv.id, pst.from_v, 'return', pst.troops,
                    private.now_ms(),
                    private.now_ms() + (dist * coalesce(spd,10) * 60000 / speed)::bigint,
                    jsonb_build_object('leader', pst.leader,
                                       'conquest_return', true,
                                       'stationed_return', true));
            if pst.leader then
              update private.leaders set status = 'marching'
               where owner = pst.owner and alive and status = 'supporting'
                 and at_v = tv.id;
            end if;
            perform private.notify(pst.owner, 'support',
              'Apoio devolvido — aldeia conquistada',
              tv.name || ' (' || tv.x || '|' || tv.y
              || ') foi conquistada; seu apoio estacionado está voltando para casa.');
          end loop;
          -- outros HOKAGE apoiando (não o defensor principal): voltam p/ casa
          for sup_leader in select * from private.leaders
                             where alive and status = 'supporting' and at_v = tv.id
                               and owner is distinct from m.owner
                               and owner is distinct from def_leader.owner
                             for update loop
            if sup_leader.home_v <> tv.id then
              dist := sqrt(power(tv.x - (select x from private.villages where id = sup_leader.home_v),2)
                         + power(tv.y - (select y from private.villages where id = sup_leader.home_v),2));
              insert into private.marches(owner, from_v, to_v, kind, troops,
                                          depart_ms, arrive_ms, meta)
              values (sup_leader.owner, tv.id, sup_leader.home_v, 'return',
                      '{}'::jsonb, private.now_ms(),
                      private.now_ms() + (dist * 10 * 60000 / speed)::bigint,
                      jsonb_build_object('leader', true, 'conquest_return', true));
              update private.leaders set status = 'marching'
               where owner = sup_leader.owner and ordinal = sup_leader.ordinal;
            end if;
          end loop;
          -- ANBU posicionados do antigo dono a partir desta aldeia: cancela
          if old_owner is not null then
            update private.anbu_posts set active = false
             where owner = old_owner and from_v = tv.id and active;
          end if;
          -- apoios de terceiros a caminho: voltam para a origem
          for sup in select * from private.marches
                      where not done and to_v = tv.id and kind = 'support'
                        and owner is distinct from m.owner
                        and not coalesce((meta->>'abandoned_support')::boolean,false)
                      for update loop
            update private.marches set done = true where id = sup.id;
            dist := sqrt(power(tv.x - (select x from private.villages where id = sup.from_v),2)
                       + power(tv.y - (select y from private.villages where id = sup.from_v),2));
            select max((private.units()->key->>'spd')::numeric) into spd
              from jsonb_object_keys(sup.troops) as key
             where (sup.troops->>key)::int > 0;
            insert into private.marches(owner, from_v, to_v, kind, troops,
                                        depart_ms, arrive_ms, meta)
            values (sup.owner, tv.id, sup.from_v, 'return', sup.troops,
                    private.now_ms(),
                    private.now_ms() + (dist * coalesce(spd,18) * 60000 / speed)::bigint,
                    coalesce(sup.meta,'{}'::jsonb)
                      || jsonb_build_object('conquest_return', true));
            if sup.owner is not null
               and coalesce((sup.meta->>'leader')::boolean,false) then
              update private.leaders set status = 'marching'
               where owner = sup.owner and alive and status = 'marching';
            end if;
            perform private.notify(sup.owner, 'support',
              'Apoio devolvido — aldeia conquistada',
              tv.name || ' (' || tv.x || '|' || tv.y
              || ') foi conquistada; seu apoio está voltando para casa.');
          end loop;
          -- HOKAGE defensor sobrevivente: volta para casa (ou nova casa)
          if def_leader.owner is not null and not def_leader_fell then
            select id into home_v2 from private.villages
             where owner = def_leader.owner and id <> tv.id
             order by id limit 1;
            if def_leader.home_v = tv.id and home_v2 is not null then
              update private.leaders set home_v = home_v2
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
              def_leader.home_v := home_v2;
            end if;
            if def_leader.home_v <> tv.id then
              dist := sqrt(power(tv.x - (select x from private.villages where id = def_leader.home_v),2)
                         + power(tv.y - (select y from private.villages where id = def_leader.home_v),2));
              insert into private.marches(owner, from_v, to_v, kind, troops,
                                          depart_ms, arrive_ms, meta)
              values (def_leader.owner, tv.id, def_leader.home_v, 'return',
                      '{}'::jsonb, private.now_ms(),
                      private.now_ms() + (dist * 10 * 60000 / speed)::bigint,
                      jsonb_build_object('leader', true, 'conquest_return', true));
              update private.leaders set status = 'marching'
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
            else
              -- sem outra aldeia: fica apoiando a conquistada (exílio);
              -- ao refundar, o recall o traz de volta
              update private.leaders set status = 'supporting', at_v = tv.id
               where owner = def_leader.owner and ordinal = def_leader.ordinal;
            end if;
          end if;
          -- HOKAGE atacante sobrevivente fica apoiando a conquistada
          if atk_leader.owner is not null and not atk_leader_fell then
            update private.leaders set status = 'supporting', at_v = tv.id
             where owner = atk_leader.owner and ordinal = atk_leader.ordinal;
            atk_leader_back := false;
          end if;
          loyalty_note := ' 🏯 CONQUISTA! Lealdade ' || loyalty_before
            || ' → 0 (queda de ' || loyalty_drop
            || '): ' || tv.name || ' agora é sua, lealdade 25. '
            || 'Tropas sobreviventes ficaram de guarnição; o Emissário ficou na aldeia.';
        else
          tv.data := jsonb_set(tv.data, '{loyalty}', to_jsonb(loyalty_after));
          loyalty_note := ' 🏯 Emissário derrubou a lealdade: '
            || loyalty_before || ' → ' || loyalty_after
            || ' (−' || loyalty_drop || ').';
        end if;
      elsif emissary_n > 0 and not win then
        loyalty_note := ' 🏯 O Emissário morreu na batalha.';
      elsif emissary_n > 0 and win and emissary_surv = 0 then
        loyalty_note := ' 🏯 Vitória, mas o Emissário morreu — lealdade intacta.';
      end if;
      -- Sannin: Jonin veterano, 2% por batalha vencida c/ perdas inimigas >=10, cap 3/aldeia
      sannin_note := '';
      sannin_from := case
        when coalesce((survivors->>'jonin_tai')::int,0) > 0 then 'jonin_tai'
        when coalesce((survivors->>'jonin_nin')::int,0) > 0 then 'jonin_nin'
        when coalesce((survivors->>'jonin_gen')::int,0) > 0 then 'jonin_gen'
        when coalesce((survivors->>'jonin')::int,0) > 0 then 'jonin'
        else null end;
      if win and not conquered and sannin_from is not null
         and own_total + support_total + pstationed_total >= 10
         and coalesce((fv.data->'troops'->>'sannin')::int,0)
             + coalesce((survivors->>'sannin')::int,0) < 3
         and random() < 0.02 then
        survivors := jsonb_set(survivors, array[sannin_from],
          to_jsonb((survivors->>sannin_from)::int - 1));
        survivors := jsonb_set(survivors, '{sannin}',
          to_jsonb(coalesce((survivors->>'sannin')::int,0) + 1));
        sannin_note := ' Um Jonin veterano se tornou SANNIN!';
      end if;
      support_note := case
        when pstationed_total > 0 then ' Apoio estacionado de jogador: '
          || pstationed_total || ' tropa(s), ' || pstationed_survivors
          || ' sobreviveu(ram) e continua(m) estacionado(s).'
        else '' end || case
        when support_total > 0 then ' Reforço de aldeias abandonadas vizinhas: '
          || support_total || ' Genin de ' || support_homes || ' aldeia(s); '
          || support_survivors || ' sobreviveu(ram) e voltou(ram) para casa.'
        when tv.owner is null and own_total = 0 then
          ' Sem tropa própria e sem apoio de vizinha: só a muralha/base defendeu.'
        else '' end;
      select name into atk_owner_name from private.players where user_id = m.owner;
      select name into def_owner_name from private.players where user_id = tv.owner;
      battle := jsonb_build_object(
        'v', 1,
        'seed', ((m.id * 1103515245 + m.arrive_ms / 1000) % 2147483647)::bigint,
        'march_id', m.id, 'at_ms', m.arrive_ms, 'win', win,
        'wall', (tv.data->'b'->>'wall')::int,
        'luck', round(luck_f, 3), 'morale', round(morale_f, 3),
        'loot', to_jsonb(loot),
        'loyalty', case when loyalty_before is null then null
          else jsonb_build_object('before', loyalty_before,
            'drop', loyalty_drop, 'after', loyalty_after,
            'conquered', conquered) end,
        'conquered', conquered,
        'fronts', fronts_json,
        'element', jsonb_build_object('attacker', atk_elem,
          'defender', def_elem, 'factor', elem_f),
        'night', night, 'hideout_protected', hide_prot,
        'live', jsonb_build_object('orders', live_orders_json,
          'retreat', retreat),
        'attacker', jsonb_build_object(
          'village', fv.name, 'x', fv.x, 'y', fv.y, 'owner', atk_owner_name,
          'troops', troops, 'survivors', battle_survivors,
          'total', (select coalesce(sum(value::int),0) from jsonb_each_text(troops)),
          'survivors_total', (select coalesce(sum(value::int),0) from jsonb_each_text(battle_survivors))),
        'defender', jsonb_build_object(
          'village', tv.name, 'x', tv.x, 'y', tv.y, 'owner', def_owner_name,
          'troops', def_troops_before, 'survivors', def_all_surv,
          'stationed_troops', stationed_before,
          'stationed_total', pstationed_total,
          'stationed_survivors', pstationed_survivors,
          'support_genin', support_total, 'support_homes', support_homes,
          'support_survivors', support_survivors,
          'total', own_total + support_total + pstationed_total,
          'survivors_total',
            (select coalesce(sum(value::int),0) from jsonb_each_text(def_all_surv))
            + support_survivors),
        'leader', jsonb_build_object(
          'attacker', case when atk_leader.owner is null then null else jsonb_build_object(
            'name', atk_leader.name, 'title', private.leader_title(atk_leader.ordinal),
            'ordinal', atk_leader.ordinal, 'element', atk_leader.element,
            'specialty', atk_leader.specialty, 'relic', atk_leader.relic,
            'level', atk_leader.level, 'xp_gain', atk_xp_gain,
            'fell', atk_leader_fell) end,
          'defender', case when def_leader.owner is null then null else jsonb_build_object(
            'name', def_leader.name, 'title', private.leader_title(def_leader.ordinal),
            'ordinal', def_leader.ordinal, 'element', def_leader.element,
            'specialty', def_leader.specialty, 'relic', def_leader.relic,
            'level', def_leader.level, 'xp_gain', def_xp_gain,
            'fell', def_leader_fell) end));
      perform private.report(m.owner,
        case when conquered then '🏯 Aldeia conquistada'
             when retreat then 'Recuo'
             when win then 'Vitória' else 'Derrota' end,
        'Ataque a ' || tv.name || ' (' || tv.x || '|' || tv.y || '): ' ||
        case when win then 'venceu' else 'perdeu' end || '. Saque: ' ||
        loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || combat_note || live_note || support_note || sannin_note || leader_note || loyalty_note,
        battle || jsonb_build_object('viewer_side', 'attacker'));
      if old_owner is not null and old_owner <> m.owner then
        perform private.report(old_owner,
          case when conquered then '🏯 Aldeia perdida — conquistada'
               when loyalty_before is not null
                 then '🏯 Lealdade caiu para ' || loyalty_after
               when win then 'Aldeia atacada' else 'Defesa venceu' end,
          fv.name || ' atacou ' || tv.name || ' (' || tv.x || '|' || tv.y || '). Saque: ' ||
          loot[1] || '/' || loot[2] || '/' || loot[3] || '. Moral: ' || round(morale_f*100) || '%.' || support_note || leader_note || loyalty_note
          || case when conquered and not exists (
                   select 1 from private.villages vv
                    where vv.owner = old_owner and vv.id <> tv.id)
               then ' Era sua última aldeia: abra o jogo e funde uma nova aldeia (sem precisar de convite).'
               else '' end,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      if def_leader.owner is not null
         and def_leader.owner is distinct from tv.owner
         and def_leader.owner is distinct from m.owner then
        perform private.report(def_leader.owner,
          case when def_leader_fell then 'HOKAGE caiu' else 'HOKAGE defendeu aldeia aliada' end,
          'Seu HOKAGE ' || def_leader.name || ' ('
          || private.leader_title(def_leader.ordinal) || ') '
          || case when def_leader_fell
               then 'caiu defendendo ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || ') — morte permanente. Um sucessor pode ser criado na Torre do Hokage.'
               else 'defendeu ' || tv.name || ' (' || tv.x || '|' || tv.y
                    || '), sobreviveu e ganhou ' || def_xp_gain || ' XP.' end,
          battle || jsonb_build_object('viewer_side', 'defender'));
      end if;
      dist := sqrt(power(tv.x - fv.x, 2) + power(tv.y - fv.y, 2));
      select max((private.units()->key->>'spd')::numeric) into spd
        from jsonb_object_keys(troops) as key where (troops->>key)::int > 0;
      -- volta mesmo se as tropas zerarem, desde que o HOKAGE sobreviva;
      -- em conquista não há retorno (guarnição + HOKAGE apoiando)
      if not conquered and (atk_leader_back
         or exists (select 1 from jsonb_each_text(survivors) where value::int > 0)) then
        insert into private.marches(owner, from_v, to_v, kind, troops, loot, depart_ms, arrive_ms, meta)
        values (m.owner, m.to_v, m.from_v, 'return',
          coalesce((select jsonb_object_agg(key, value::int)
                      from jsonb_each_text(survivors) where value::int > 0), '{}'::jsonb),
          to_jsonb(loot), private.now_ms(),
          private.now_ms() + (dist * coalesce(spd,10) * 60000 / speed)::bigint,
          case when atk_leader_back then jsonb_build_object('leader', true)
               else '{}'::jsonb end);
      end if;
    end if;
    update private.villages set data = fv.data where id = fv.id;
    if conquered then
      update private.villages set data = tv.data, owner = m.owner
       where id = tv.id;
    else
      update private.villages set data = tv.data where id = tv.id;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.get_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare uid uuid := auth.uid(); v record;
  leader_obj jsonb; lineage jsonb; next_ord int;
begin
  if uid is null then raise exception 'não autenticado'; end if;
  perform private.process_due_events();
  perform private.leader_tick();
  for v in select * from private.villages where owner = uid for update loop
    update private.villages set data = private.tick_data(v.data) where id = v.id;
  end loop;
  select private.leader_json(l) into leader_obj
    from private.leaders l where l.owner = uid and l.alive;
  select coalesce(jsonb_agg(private.leader_json(l) order by l.ordinal), '[]'::jsonb),
         coalesce(max(l.ordinal),0) + 1
    into lineage, next_ord
    from private.leaders l where l.owner = uid;
  return jsonb_build_object(
    'serverTime', private.now_ms(),
    'world', jsonb_build_object('min',450,'max',549,'cx',500,'cy',500,
      'speed',(select world_speed from private.game_config where id=1),
      'timezone',(select timezone from private.game_config where id=1)),
    'villages', coalesce((select jsonb_agg(to_jsonb(vv) order by vv.id)
      from private.villages vv where vv.owner = uid), '[]'::jsonb),
    'marches', coalesce((select jsonb_agg(jsonb_build_object(
        'id',mm.id,'from_v',mm.from_v,'to_v',mm.to_v,'kind',mm.kind,
        'troops',mm.troops,'loot',mm.loot,'meta',mm.meta,
        'depart_ms',mm.depart_ms,
        'arrive_ms',mm.arrive_ms,'done',mm.done,
        'from_x',fv.x,'from_y',fv.y,'to_x',tv.x,'to_y',tv.y,
        'from_name',fv.name,'to_name',tv.name) order by mm.arrive_ms)
      from private.marches mm
      join private.villages fv on fv.id = mm.from_v
      join private.villages tv on tv.id = mm.to_v
      where mm.owner = uid and not mm.done), '[]'::jsonb),
    'reports', coalesce((select jsonb_agg(to_jsonb(rr) order by rr.at_ms desc)
      from (select * from private.reports where account = uid order by at_ms desc limit 30) rr), '[]'::jsonb),
    'players', coalesce((select jsonb_agg(jsonb_build_object(
        'name',p.name,'x',vv.x,'y',vv.y,'village',vv.name,
        'clan_tag', (select c.tag from private.clan_members cm
                       join private.clans c on c.id = cm.clan_id
                      where cm.user_id = p.user_id)))
      from private.villages vv join private.players p on p.user_id = vv.owner), '[]'::jsonb),
    'build', private.buildings(), 'units', private.units(),
    'anbu_posts', coalesce((select jsonb_agg(to_jsonb(ap) order by ap.id)
      from private.anbu_posts ap where ap.owner = uid and ap.active), '[]'::jsonb),
    'incoming', private.incoming_marches(uid),
    'leader', leader_obj,
    'leader_lineage', lineage,
    'next_ordinal', next_ord,
    'me', (select name from private.players where user_id = uid),
    'unread_msgs', (select count(*) from private.messages
                     where to_user = uid and not read),
    'clan_id', private.my_clan(uid),
    'unread_notifs', (select count(*) from private.notifications
                     where account = uid and not read),
    'live_battles', coalesce((select jsonb_agg(jsonb_build_object(
        'march_id', mm.id,
        'side', case when mm.owner = uid then 'attacker' else 'defender' end,
        'from_name', fv.name, 'from_x', fv.x, 'from_y', fv.y,
        'to_name', tv.name, 'to_x', tv.x, 'to_y', tv.y,
        'arrive_ms', mm.arrive_ms,
        'troops', case when mm.owner = uid then mm.troops else null end,
        'leader', coalesce((mm.meta->>'leader')::boolean,false),
        'my_orders', coalesce((select jsonb_agg(jsonb_build_object(
            'phase', lo.phase, 'action', lo.action) order by lo.phase)
          from private.live_orders lo
         where lo.march_id = mm.id and lo.account = uid), '[]'::jsonb))
        order by mm.arrive_ms)
      from private.marches mm
      join private.villages fv on fv.id = mm.from_v
      join private.villages tv on tv.id = mm.to_v
     where mm.kind = 'attack' and not mm.done
       and mm.arrive_ms > private.now_ms()
       and mm.arrive_ms <= private.now_ms() + 90000
       and mm.owner is not null and tv.owner is not null
       and (mm.owner = uid or tv.owner = uid)), '[]'::jsonb),
    'stationed', coalesce((select jsonb_agg(jsonb_build_object(
        'id', st.id, 'village_id', st.village_id, 'from_v', st.from_v,
        'troops', st.troops, 'leader', st.leader,
        'owner_name', (select name from private.players where user_id = st.owner),
        'mine', st.owner = uid,
        'host_mine', hv.owner = uid,
        'host_name', hv.name, 'host_x', hv.x, 'host_y', hv.y,
        'from_name', fv.name, 'from_x', fv.x, 'from_y', fv.y,
        'arrived_ms', st.arrived_ms) order by st.id)
      from private.stationed_troops st
      join private.villages hv on hv.id = st.village_id
      join private.villages fv on fv.id = st.from_v
     where st.owner = uid or hv.owner = uid), '[]'::jsonb),
    'population', coalesce((select jsonb_object_agg(vv.id::text, jsonb_build_object(
        'used', private.pop_used(vv.id, vv.data), 'cap', private.farm_cap(vv.data)))
      from private.villages vv where vv.owner = uid), '{}'::jsonb));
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
          'x',xx,'y',yy,'name','Aldeia abandonada','owner',null,
          'clan_tag',null,'relation',null,
          'element', private.village_element('{}'::jsonb, xx, yy),
          'bonus', private.bonus_kind(xx, yy),
          'points', 30 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2)*5,
          'levels', 6 + (abs(hashtextextended(xx::text||':'||yy::text,7))%2), 'stationed_support_genin', 0));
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
    and exists (select 1 from private.anbu_posts ap
      where ap.owner = auth.uid() and ap.active and ap.arrive_ms <= private.now_ms()
        and (sqrt(power(fv.x-ap.x,2)+power(fv.y-ap.y,2)) <= 5
          or sqrt(power(tv.x-ap.x,2)+power(tv.y-ap.y,2)) <= 5));
  select coalesce(jsonb_agg(to_jsonb(ap) order by ap.id), '[]'::jsonb) into posts
    from private.anbu_posts ap where ap.owner = auth.uid() and ap.active;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out,
    'support_marches', marches, 'revealed_marches', revealed, 'anbu_posts', posts,
    'incoming', private.incoming_marches(auth.uid()));
end $$;

revoke all on function private.pop_used(bigint,jsonb),
  private.process_due_events() from public, anon, authenticated;
revoke all on function public.clan_invite(text), public.clan_kick(text),
  public.clan_transfer(text), public.clan_set_role(text,text),
  public.clan_edit(text,text,text), public.clan_dissolve(),
  public.clan_set_diplomacy(text,text), public.get_clan(),
  public.forum_topic_pin(bigint,boolean), public.forum_post_delete(bigint),
  public.support_recall(bigint), public.get_rankings(),
  public.player_profile(text), public.get_state(),
  public.map_around(int,int)
  from public, anon;
grant execute on function public.clan_invite(text), public.clan_kick(text),
  public.clan_transfer(text), public.clan_set_role(text,text),
  public.clan_edit(text,text,text), public.clan_dissolve(),
  public.clan_set_diplomacy(text,text), public.get_clan(),
  public.forum_topic_pin(bigint,boolean), public.forum_post_delete(bigint),
  public.support_recall(bigint), public.get_rankings(),
  public.player_profile(text), public.get_state(),
  public.map_around(int,int)
  to authenticated;
