-- Império Shinobi — migração 034: relatórios e notificações só 3 dias
-- João 2026-12-27: "Relatórios e notificações devem ficar só por
-- 3 dias o max".
--
-- REGRA: private.reports e private.notifications com at_ms mais
-- velho que 3 dias (259200000 ms) são APAGADOS de verdade (não só
-- escondidos): some da lista, do badge de não lidos e o replay de
-- batalha do relatório vai junto. Relatório compartilhado é cópia
-- com at_ms novo (027), então cada cópia vive 3 dias do
-- compartilhamento. Mensagens/fórum/clã NÃO são tocados.
--
-- MECANISMO: private.cleanup_reports_notifications() + pg_cron a
-- cada 15 min (job 'imperio-limpeza-3d'), então o excesso além dos
-- 3 dias é no máximo ~15 min. Não mexe no process_due_events
-- (corpo vivo compacto, âncora arriscada) nem no cliente: listas e
-- badges só encolhem, cliente atual degrada sem mudança.
-- Ao aplicar, roda a limpeza uma vez na hora (apaga o que já tiver
-- mais de 3 dias) — backup do mundo antes, regra da casa.
-- Idempotente. Sem pg_cron (banco descartável) só cria a função.

create index if not exists reports_at_ms_idx
  on private.reports (at_ms);
create index if not exists notifications_at_ms_idx
  on private.notifications (at_ms);

create or replace function private.cleanup_reports_notifications()
returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare cutoff bigint := private.now_ms() - 259200000; -- 3 dias
  n_reports int; n_notifs int;
begin
  delete from private.reports where at_ms < cutoff;
  get diagnostics n_reports = row_count;
  delete from private.notifications where at_ms < cutoff;
  get diagnostics n_notifs = row_count;
  return jsonb_build_object(
    'reports_deleted', n_reports,
    'notifications_deleted', n_notifs,
    'cutoff_ms', cutoff);
end $$;
revoke all on function private.cleanup_reports_notifications()
  from public, anon, authenticated;

-- Agenda a limpeza a cada 15 min se o pg_cron existir (Supabase
-- vivo tem; PGlite descartável não). Reaplicar atualiza o job.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('imperio-limpeza-3d', '*/15 * * * *',
      'select private.cleanup_reports_notifications()');
  end if;
end $$;

-- Limpeza imediata do que já passou de 3 dias.
select private.cleanup_reports_notifications();
