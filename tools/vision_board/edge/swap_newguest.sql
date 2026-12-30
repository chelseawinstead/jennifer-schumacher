-- New guest form for seat swaps (Dec 30 2026): Jennifer sends a person who isn't on the waitlist a link to a short form.
-- They fill in the same details as registration, then text/call the guest whose seat they're taking to pay them, and tap "I've paid".
alter table vision_board.registrations
  add column if not exists swap_invite uuid,          -- on the paid guest giving up a seat: the token in their new-guest form link
  add column if not exists swap_for uuid,             -- on the new guest: whose seat they're taking (hidden from other swap pages)
  add column if not exists swap_paid_said_at timestamptz; -- on the new guest: when they tapped "I've paid"
create unique index if not exists registrations_swap_invite_key on vision_board.registrations (swap_invite) where swap_invite is not null;
update vision_board.registrations set swap_invite = gen_random_uuid() where swap_started_at is not null and swap_invite is null;

-- what the new-guest form page shows
create or replace function vision_board.swap_join_page(p_k uuid)
 returns jsonb language plpgsql stable set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare s vision_board.settings; r vision_board.registrations; n vision_board.registrations;
begin
  select * into s from vision_board.settings where id = 1;
  select * into r from vision_board.registrations where swap_invite = p_k and track = 'paid';
  if not found then return jsonb_build_object('ok', false); end if;
  if r.status <> 'paid' or r.swap_started_at is null then
    select * into n from vision_board.registrations where id = r.swapped_with;
    return jsonb_build_object('ok', true, 'closed', true, 'old_first', r.first_name,
      'done_first', case when n.swap_for = r.id then n.first_name end);
  end if;
  select * into n from vision_board.registrations where id = r.swap_pending_with and swap_for = r.id;
  return jsonb_build_object('ok', true, 'old_first', r.first_name, 'old_last', r.last_name, 'old_phone', r.phone, 'price', s.price,
    'joined', case when n.id is null then null else jsonb_build_object('first_name', n.first_name, 'paid_said_at', n.swap_paid_said_at) end);
end $function$;

-- the new guest submits the form: saved on the paid waitlist, set aside for this seat only, and linked to the swap
create or replace function vision_board.swap_join(p_k uuid, p_first text, p_last text, p_email text, p_phone text, p_street text, p_street2 text, p_city text, p_state text, p_zip text, p_company text)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare s vision_board.settings; r vision_board.registrations; ex vision_board.registrations; nid uuid;
begin
  perform pg_advisory_xact_lock(hashtext('vision_board.register'));
  select * into s from vision_board.settings where id = 1;
  select * into r from vision_board.registrations where swap_invite = p_k and track = 'paid' and status = 'paid' and swap_started_at is not null;
  if not found then return jsonb_build_object('ok', false, 'error', 'closed'); end if;
  if lower(trim(p_email)) = lower(r.email) then return jsonb_build_object('ok', false, 'error', 'same_person'); end if;
  select * into ex from vision_board.registrations
   where event_year = s.event_year and track = 'paid' and lower(email) = lower(trim(p_email))
   order by (status in ('paid','pending')) desc, created_at desc limit 1;
  if found and ex.status in ('paid','pending') then return jsonb_build_object('ok', false, 'error', 'already_registered'); end if;
  if found then
    update vision_board.registrations set first_name = trim(p_first), last_name = trim(p_last), phone = trim(p_phone), street = trim(p_street),
      street2 = nullif(trim(coalesce(p_street2,'')),''), city = trim(p_city), state = upper(trim(p_state)), zip = trim(p_zip),
      company = nullif(trim(coalesce(p_company,'')),''), status = 'waitlist', hold_expires_at = null, status_changed_at = now(),
      swap_for = r.id, swap_paid_said_at = null
     where id = ex.id;
    nid := ex.id;
  else
    insert into vision_board.registrations (code, event_year, first_name, last_name, email, phone, street, street2, city, state, zip, company, amount, status, track, swap_for)
    values (vision_board.random_code(), s.event_year, trim(p_first), trim(p_last), lower(trim(p_email)), trim(p_phone), trim(p_street), nullif(trim(coalesce(p_street2,'')),''),
            trim(p_city), upper(trim(p_state)), trim(p_zip), nullif(trim(coalesce(p_company,'')),''), s.price, 'waitlist', 'paid', r.id)
    returning id into nid;
  end if;
  -- anyone who filled out this form earlier goes back to the regular waitlist
  update vision_board.registrations set swap_for = null, swap_paid_said_at = null where swap_for = r.id and id <> nid and status <> 'paid';
  update vision_board.registrations set swap_pending_with = nid, swap_requested_at = now() where id = r.id;
  return vision_board.swap_join_page(p_k) || jsonb_build_object('new_id', nid);
end $function$;

-- the new guest taps "I've paid": that completes the swap
create or replace function vision_board.swap_join_paid(p_k uuid)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare r vision_board.registrations; n vision_board.registrations; res jsonb;
begin
  select * into r from vision_board.registrations where swap_invite = p_k and track = 'paid' and status = 'paid' and swap_started_at is not null;
  if not found then return jsonb_build_object('ok', false, 'error', 'closed'); end if;
  select * into n from vision_board.registrations where id = r.swap_pending_with and swap_for = r.id and status = 'waitlist';
  if not found then return jsonb_build_object('ok', false, 'error', 'not_joined'); end if;
  -- they say they've paid: the seat is officially theirs. The old guest goes to Cancelled, seats move.
  update vision_board.registrations set swap_paid_said_at = coalesce(swap_paid_said_at, now()) where id = n.id;
  res := vision_board.team_action(r.id, 'swap', n.id::text);
  if not coalesce((res->>'ok')::boolean, false) then return res; end if;
  return vision_board.swap_join_page(p_k) || jsonb_build_object('done', true, 'new_id', n.id, 'old_id', r.id);
end $function$;

-- the guest's own seat-swap page: their new guest (if any) shows first; people set aside for someone else's seat don't show
create or replace function vision_board.seat_swap_page(p_id uuid)
 returns jsonb language plpgsql stable set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare s vision_board.settings; r vision_board.registrations; pend vision_board.registrations;
begin
  select * into s from vision_board.settings where id = 1;
  select * into r from vision_board.registrations where id = p_id and track = 'paid';
  if not found then return jsonb_build_object('ok', false); end if;
  if r.status <> 'paid' or r.swap_started_at is null then
    return jsonb_build_object('ok', true, 'first_name', r.first_name, 'closed', true,
      'swapped_to', (select first_name || ' ' || last_name from vision_board.registrations where id = r.swapped_with));
  end if;
  select * into pend from vision_board.registrations where id = r.swap_pending_with;
  return jsonb_build_object('ok', true, 'first_name', r.first_name, 'code', r.code,
    'pending', case when pend.id is null then null else jsonb_build_object('name', pend.first_name || ' ' || pend.last_name, 'at', r.swap_requested_at) end,
    'people', coalesce((
      select jsonb_agg(jsonb_build_object('pid', public_id::text, 'first_name', first_name, 'last_name', last_name, 'phone', phone,
        'city', city, 'state', state, 'company', company, 'mine', swap_for is not distinct from r.id, 'paid_said', swap_paid_said_at is not null)
        order by (swap_for is not distinct from r.id) desc, created_at)
      from vision_board.registrations where event_year = s.event_year and track = 'paid' and status = 'waitlist' and (swap_for is null or swap_for = r.id)), '[]'::jsonb));
end $function$;

-- team_action: swap_start also makes the new-guest form link; Stop swap sends anyone who filled out the form back to the regular waitlist
create or replace function vision_board.team_action(p_id uuid, p_action text, p_value text default null)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare r vision_board.registrations; n vision_board.registrations; nid uuid;
begin
  if p_action not in ('waitlist','not_invited','swap','swap_clear','swap_start') then return vision_board.team_action_base(p_id, p_action, p_value); end if;
  perform pg_advisory_xact_lock(hashtext('vision_board.register'));
  select * into r from vision_board.registrations where id = p_id;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if r.track = 'speaker' then return jsonb_build_object('ok', false, 'error', 'bad_action'); end if;
  if p_action = 'waitlist' then
    if r.status = 'paid' then return jsonb_build_object('ok', false, 'error', 'bad_action'); end if;
    update vision_board.registrations set status='waitlist', hold_expires_at=null, paid_at=null, status_changed_at=now() where id=p_id;
  elsif p_action = 'not_invited' then
    if r.status = 'paid' then return jsonb_build_object('ok', false, 'error', 'bad_action'); end if;
    update vision_board.registrations set status='not_invited', hold_expires_at=null, status_changed_at=now(), swap_for=null where id=p_id;
  elsif p_action = 'swap_start' then
    if r.status <> 'paid' then return jsonb_build_object('ok', false, 'error', 'bad_action'); end if;
    update vision_board.registrations set swap_started_at = coalesce(swap_started_at, now()), swap_invite = coalesce(swap_invite, gen_random_uuid()) where id=p_id;
  elsif p_action = 'swap_clear' then
    update vision_board.registrations set swap_pending_with = null, swap_requested_at = null, swap_started_at = null where id=p_id;
    update vision_board.registrations set swap_for = null, swap_paid_said_at = null where swap_for = p_id and status <> 'paid';
  else
    -- swap: r (paid) gives their seat to p_value, or to the person they picked / who filled out the new-guest form.
    begin nid := coalesce(nullif(p_value, '')::uuid, r.swap_pending_with); exception when others then return jsonb_build_object('ok', false, 'error', 'bad_value'); end;
    select * into n from vision_board.registrations where id = nid;
    if not found or r.status <> 'paid' or n.status = 'paid' or n.track <> r.track or n.id = r.id then
      return jsonb_build_object('ok', false, 'error', 'bad_swap');
    end if;
    update vision_board.registrations set status='cancelled', hold_expires_at=null, status_changed_at=now(), swapped_with=n.id, swap_pending_with=null, swap_started_at=null,
      notes = concat_ws(E'\n', nullif(notes,''), 'Gave their seat to ' || n.first_name || ' ' || n.last_name || ' (' || n.code || ') on ' || to_char(now() at time zone 'America/Phoenix', 'Mon DD') || '.')
     where id = r.id;
    update vision_board.registrations set status='paid', paid_at=now(), hold_expires_at=null, status_changed_at=now(), swapped_with=r.id,
      notes = concat_ws(E'\n', nullif(notes,''), 'Took ' || r.first_name || ' ' || r.last_name || '''s (' || r.code || ') seat on ' || to_char(now() at time zone 'America/Phoenix', 'Mon DD') || '. Paid them directly, no Zelle owed.')
     where id = n.id;
    -- anyone else who filled out this seat's form goes back to the regular waitlist
    update vision_board.registrations set swap_for = null, swap_paid_said_at = null where swap_for = r.id and id <> n.id and status <> 'paid';
    update vision_board.seat_assignments set registration_id = n.id where registration_id = r.id;
    return jsonb_build_object('ok', true, 'track', r.track, 'new_id', n.id);
  end if;
  return jsonb_build_object('ok', true, 'track', r.track);
end $function$;
