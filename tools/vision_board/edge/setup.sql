-- Setup tab (Dec 30 2026): one place for each year's event basics. Seats, price, hold hours, Zelle, local spots,
-- registration on/off and the app end date already drive the site; the rest is saved for the 2028 copy.
alter table vision_board.settings add column if not exists setup jsonb not null default '{}'::jsonb;
update vision_board.settings set setup = jsonb_build_object(
  'event_name', 'Vision Board Crew', 'start_date', '2027-01-08', 'end_date', '2027-01-09',
  'friday_time', '3:30 – 5:00 PM', 'saturday_time', '9:00 AM – 12:30 PM', 'party_time', '2:00 – 6:00 PM',
  'charity', 150, 'contact_phone', '(480) 322-2593', 'contact_email', 'jennifer@schumacherliving.com', 'notes', '')
 where id = 1 and setup = '{}'::jsonb;

create or replace function vision_board.team_setup()
 returns jsonb language sql stable set search_path to 'vision_board','pg_catalog'
as $function$
  select jsonb_build_object('ok', true, 'event_year', s.event_year, 'setup', s.setup,
    'capacity', s.capacity, 'team_capacity', vision_board.team_cap(s), 'price', s.price, 'hold_hours', s.hold_hours, 'zelle_to', s.zelle_to,
    'local_capacity', s.local_capacity, 'local_team_capacity', vision_board.local_cap(s), 'registration_open', s.registration_open, 'local_open', s.local_open,
    'agenda_closes_at', s.agenda_closes_at, 'venue', coalesce(s.guide->'venue', '{}'::jsonb),
    'taken', vision_board.spots_taken(s.event_year), 'local_taken', vision_board.local_taken(s.event_year))
  from vision_board.settings s where id = 1
$function$;

create or replace function vision_board.team_setup_save(p jsonb)
 returns jsonb language plpgsql set search_path to 'vision_board','pg_catalog'
as $function$
declare s vision_board.settings; cap int; tcap int; lcap int; ltcap int; v_price int; v_hold int; closes timestamptz; v jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('vision_board.register'));
  select * into s from vision_board.settings where id = 1;
  cap := coalesce((p->>'capacity')::int, s.capacity);
  tcap := coalesce((p->>'team_capacity')::int, vision_board.team_cap(s));
  lcap := coalesce((p->>'local_capacity')::int, s.local_capacity);
  ltcap := coalesce((p->>'local_team_capacity')::int, vision_board.local_cap(s));
  v_price := coalesce((p->>'price')::int, s.price);
  v_hold := coalesce((p->>'hold_hours')::int, s.hold_hours);
  if cap < 1 or cap > 500 then return jsonb_build_object('ok', false, 'error', 'capacity'); end if;
  if tcap < cap or tcap > 500 then return jsonb_build_object('ok', false, 'error', 'team_capacity'); end if;
  if tcap < vision_board.spots_taken(s.event_year) then return jsonb_build_object('ok', false, 'error', 'below_taken', 'taken', vision_board.spots_taken(s.event_year)); end if;
  if lcap < 0 or lcap > 500 or ltcap < lcap or ltcap > 500 then return jsonb_build_object('ok', false, 'error', 'local'); end if;
  if ltcap < vision_board.local_taken(s.event_year) then return jsonb_build_object('ok', false, 'error', 'local_below_taken', 'taken', vision_board.local_taken(s.event_year)); end if;
  if v_price < 0 or v_price > 100000 then return jsonb_build_object('ok', false, 'error', 'price'); end if;
  if v_hold < 1 or v_hold > 720 then return jsonb_build_object('ok', false, 'error', 'hold_hours'); end if;
  begin closes := coalesce(nullif(p->>'agenda_closes_at','')::timestamptz, s.agenda_closes_at); exception when others then return jsonb_build_object('ok', false, 'error', 'agenda_closes_at'); end;
  v := coalesce(s.guide->'venue', '{}'::jsonb) || coalesce(p->'venue', '{}'::jsonb);
  update vision_board.settings set capacity = cap, team_capacity = tcap, local_capacity = lcap, local_team_capacity = ltcap,
    price = v_price, hold_hours = v_hold, zelle_to = coalesce(nullif(trim(p->>'zelle_to'),''), zelle_to),
    registration_open = coalesce((p->>'registration_open')::boolean, registration_open), local_open = coalesce((p->>'local_open')::boolean, local_open),
    agenda_closes_at = closes, guide = jsonb_set(coalesce(guide,'{}'::jsonb), '{venue}', v),
    setup = setup || coalesce(p->'setup', '{}'::jsonb), updated_at = now()
   where id = 1;
  return vision_board.team_setup();
end $function$;
