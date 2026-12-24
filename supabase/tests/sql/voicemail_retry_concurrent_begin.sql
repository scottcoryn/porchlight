-- Concurrent initial-call claims. Run only against a local disposable database.
\set ON_ERROR_STOP on

create or replace function pg_temp.assert_true(p_ok boolean, p_message text)
returns void
language plpgsql
as $$
begin
  if not p_ok then
    raise exception 'assertion failed: %', p_message;
  end if;
end;
$$;

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '22222222-2222-2222-2222-222222222222',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-11',
  '2026-12-12T06:00:00Z',
  'escalating'
)
on conflict (teen_id, night_date) do nothing;

insert into public.escalations (night_id)
values ('22222222-2222-2222-2222-222222222222')
on conflict (night_id) do nothing;

select public.begin_voice_attempt(
  '22222222-2222-2222-2222-222222222222'::uuid,
  1::smallint,
  1::smallint
) as claim;
