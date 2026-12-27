-- Império Shinobi — map_around devolve evolução da aldeia (pontos + nível somado)
-- para o ícone no mapa crescer com a aldeia. NÃO executar sem aprovação do João.
create or replace function public.map_around(p_x int, p_y int) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare out jsonb := '[]'::jsonb; xx int; yy int; r record;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  for yy in greatest(450,p_y-5)..least(549,p_y+5) loop
    for xx in greatest(450,p_x-7)..least(549,p_x+7) loop
      select v.x, v.y, v.name, p.name as owner,
        coalesce((select sum((value::int)*(value::int)*2 + (value::int)*3)
                    from jsonb_each_text(v.data->'b')), 0)::int as points,
        coalesce((select sum(value::int) from jsonb_each_text(v.data->'b')), 0)::int as levels
        into r
        from private.villages v left join private.players p on p.user_id = v.owner
       where v.x = xx and v.y = yy;
      if found then out := out || jsonb_build_array(to_jsonb(r));
      elsif private.seeded_abandoned(xx,yy) then
        -- abandonada ainda não materializada: mesma base de ensure_abandoned
        -- (6 edifícios nível 1 = 30 pontos + muralha (x*y)%3)
        out := out || jsonb_build_array(jsonb_build_object(
          'x',xx,'y',yy,'name','Aldeia abandonada','owner',null,
          'points', 30 + ((xx*yy)%3)*((xx*yy)%3)*2 + ((xx*yy)%3)*3,
          'levels', 6 + (xx*yy)%3));
      end if;
    end loop;
  end loop;
  return jsonb_build_object('serverTime', private.now_ms(), 'villages', out);
end $$;
revoke all on function public.map_around(int,int) from public, anon;
grant execute on function public.map_around(int,int) to authenticated;
