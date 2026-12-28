-- 039: visibilidade de marchas no mapa.
-- Aliadas (mesmo clã ou diplomacia ally) sempre; inimiga contra você/aliado;
-- qualquer marcha cuja POSIÇÃO ATUAL esteja a <=5 da sua aldeia/ANBU
-- (Byakugan <=8). Ao sair do raio, some na próxima atualização (sem memória).
create or replace function private.is_ally(p_uid uuid, p_other uuid) returns boolean
language sql stable security definer set search_path=private,public as $$
 select coalesce(p_other is not null and p_other<>p_uid and (
  (private.my_clan(p_uid) is not null and private.my_clan(p_other)=private.my_clan(p_uid))
  or exists(select 1 from private.clan_diplomacy d
    join private.clans c on c.tag=d.other_tag
    where d.clan_id=private.my_clan(p_uid) and d.relation='ally'
      and c.id=private.my_clan(p_other))),false)
$$;
revoke all on function private.is_ally(uuid,uuid) from public,anon,authenticated;

create or replace function private.visible_marches(p_uid uuid) returns jsonb
language sql stable security definer set search_path=private,public as $$
 with base as (
  select m.*,fv.x fx,fv.y fy,tv.x tx,tv.y ty,tv.owner target_owner,
   least(1,greatest(0,(private.now_ms()-m.depart_ms)::numeric/greatest(1,m.arrive_ms-m.depart_ms))) f
  from private.marches m
  join private.villages fv on fv.id=m.from_v
  join private.villages tv on tv.id=m.to_v
  where not m.done and m.owner is distinct from p_uid
 ), pos as (
  select *, fx+(tx-fx)*f px, fy+(ty-fy)*f py,
   private.is_ally(p_uid,owner) ally_owner,
   private.is_ally(p_uid,target_owner) ally_target,
   exists(select 1 from private.villages v where v.owner=p_uid
     and sqrt(power(px0.x-v.x,2)+power(px0.y-v.y,2))<=5) near_village
  from (select *, fx+(tx-fx)*f x, fy+(ty-fy)*f y from base) px0
 ), flagged as (
  select *,
   exists(select 1 from private.anbu_posts ap where ap.owner=p_uid and ap.active
     and ap.arrive_ms<=private.now_ms()
     and sqrt(power(px-ap.x,2)+power(py-ap.y,2))<=5) near_anbu,
   (exists(select 1 from private.villages bv where bv.owner=p_uid and bv.data->>'doujutsu'='bya')
    and exists(select 1 from private.villages v where v.owner=p_uid
      and sqrt(power(px-v.x,2)+power(py-v.y,2))<=8)) byakugan
  from pos
 )
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',id,'from_x',fx,'from_y',fy,'to_x',tx,'to_y',ty,'kind',kind,
   'owner_name',(select name from private.players where user_id=owner),
   'relation',case when ally_owner then 'ally' else 'enemy' end,
   'reason',case when ally_owner then 'ally'
     when near_anbu then 'anbu' when near_village then 'near_village'
     when byakugan then 'byakugan'
     when target_owner=p_uid then 'incoming'
     when ally_target and kind='attack' then 'ally_target'
     else 'visible' end,
   'troops_known', ally_owner or near_anbu or near_village or byakugan,
   'troops',case when ally_owner or near_anbu or near_village or byakugan
     then troops else '{}'::jsonb end,
   'depart_ms',depart_ms,'arrive_ms',arrive_ms) order by arrive_ms),'[]'::jsonb)
 from flagged
 where ally_owner
    or (kind='attack' and (target_owner=p_uid or ally_target))
    or near_village or near_anbu or byakugan
$$;
revoke all on function private.visible_marches(uuid) from public,anon,authenticated;

do $$
declare def text;
begin
 select pg_get_functiondef(p.oid) into def from pg_proc p
  join pg_namespace ns on ns.oid=p.pronamespace
  where ns.nspname='public' and p.proname='map_around';
 if def is null then raise exception '039: map_around não existe'; end if;
 if position('visible_marches' in def)=0 then
  def:=replace(def,'''revealed_marches'', revealed',
    '''revealed_marches'', private.visible_marches(auth.uid())');
  if position('visible_marches' in def)=0 then
   raise exception '039 anchor revealed_marches'; end if;
  execute def;
 end if;
end $$;
