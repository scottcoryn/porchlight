-- Parents can correct families.timezone from Settings after a move or a wrong zone.
-- RLS policy "families parent update" already limits the row to a family parent.
-- iOS PATCHes only the timezone column.

grant update (timezone) on table public.families to authenticated;
