-- Waitlist tools (Dec 30 2026): Not invited list, move back to waitlist, private seat-swap page, one-click swap.
alter table vision_board.registrations drop constraint registrations_status_check;
alter table vision_board.registrations add constraint registrations_status_check
  check (status = any (array['pending','paid','expired','cancelled','waitlist','not_invited']));
alter table vision_board.registrations add column if not exists swapped_with uuid;
alter table vision_board.registrations add column if not exists swap_pending_with uuid;
alter table vision_board.registrations add column if not exists swap_requested_at timestamptz;
alter table vision_board.registrations add column if not exists swap_started_at timestamptz;
alter table vision_board.registrations add column if not exists offer_expired_at timestamptz;

-- an unpaid seat hold that runs out sends a paid-track guest back to the waitlist (tagged "Offer expired"), not out of the list
create or replace function vision_board.expire_stale()
 returns void language sql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
  update vision_board.registrations
     set status = case when track = 'paid' then 'waitlist' else 'expired' end,
         hold_expires_at = case when track = 'paid' then null else hold_expires_at end,
         offer_expired_at = case when track = 'paid' then now() else offer_expired_at end,
         status_changed_at = now()
   where status = 'pending' and hold_expires_at < now();
$function$;

-- random codes (VB-7KQ4M) so the order people signed up in can't be worked out from their code
create or replace function vision_board.random_code()
 returns text language plpgsql volatile set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; c text; i int;
begin
  loop
    c := 'VB-';
    for i in 1..5 loop c := c || substr(a, 1 + floor(random() * length(a))::int, 1); end loop;
    exit when not exists (select 1 from vision_board.registrations where code = c);
  end loop;
  return c;
end $function$;

-- someone on the private Not invited list who registers again quietly lands back on it
create or replace function vision_board.register(p_first text, p_last text, p_email text, p_phone text, p_street text, p_street2 text, p_city text, p_state text, p_zip text, p_company text)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare s vision_board.settings; existing vision_board.registrations; new_status text; new_code text; hold timestamptz;
begin
  perform pg_advisory_xact_lock(hashtext('vision_board.register'));
  perform vision_board.expire_stale();
  select * into s from vision_board.settings where id = 1;
  if not s.registration_open then return jsonb_build_object('ok', false, 'error', 'closed'); end if;
  select * into existing from vision_board.registrations
   where event_year = s.event_year and track = 'paid' and lower(email) = lower(trim(p_email)) and status in ('pending','paid','waitlist','not_invited')
   order by (status = 'not_invited') desc, created_at desc limit 1;
  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'code', existing.code,
      'status', case when existing.status = 'not_invited' then 'waitlist' else existing.status end,
      'hold_expires_at', existing.hold_expires_at, 'price', existing.amount, 'zelle_to', s.zelle_to, 'first_name', existing.first_name);
  end if;
  if vision_board.spots_taken(s.event_year) < s.capacity then new_status := 'pending'; hold := now() + make_interval(hours => s.hold_hours);
  else new_status := 'waitlist'; hold := null; end if;
  new_code := vision_board.random_code();
  insert into vision_board.registrations (code, event_year, first_name, last_name, email, phone, street, street2, city, state, zip, company, amount, status, hold_expires_at, track)
  values (new_code, s.event_year, trim(p_first), trim(p_last), lower(trim(p_email)), trim(p_phone), trim(p_street), nullif(trim(coalesce(p_street2,'')),''),
          trim(p_city), upper(trim(p_state)), trim(p_zip), nullif(trim(coalesce(p_company,'')),''), s.price, new_status, hold, 'paid');
  return jsonb_build_object('ok', true, 'duplicate', false, 'code', new_code, 'status', new_status, 'hold_expires_at', hold,
    'price', s.price, 'zelle_to', s.zelle_to, 'first_name', trim(p_first));
end $function$;

create or replace function vision_board.guest_view(p_id uuid)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare r vision_board.registrations; s vision_board.settings;
begin
  perform vision_board.expire_stale();
  select * into s from vision_board.settings where id = 1;
  select * into r from vision_board.registrations where id = p_id;
  if not found then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true, 'first_name', r.first_name, 'code', r.code,
    'status', case when r.status = 'not_invited' then 'waitlist' else r.status end,
    'hold_expires_at', r.hold_expires_at, 'price', r.amount, 'zelle_to', s.zelle_to,
    'directory_opt_in', r.directory_opt_in);
end $function$;

-- the private seat-swap page: a paid guest's own link (?r=<their id>) shows the paid waitlist, oldest first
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
        'city', city, 'state', state, 'company', company) order by created_at)
      from vision_board.registrations where event_year = s.event_year and track = 'paid' and status = 'waitlist'), '[]'::jsonb));
end $function$;

-- wrap team_action: new actions waitlist / not_invited / swap, everything else unchanged
alter function vision_board.team_action(uuid, text, text) rename to team_action_base;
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
    update vision_board.registrations set status='not_invited', hold_expires_at=null, status_changed_at=now() where id=p_id;
  elsif p_action = 'swap_start' then
    if r.status <> 'paid' then return jsonb_build_object('ok', false, 'error', 'bad_action'); end if;
    update vision_board.registrations set swap_started_at = coalesce(swap_started_at, now()) where id=p_id;
  elsif p_action = 'swap_clear' then
    update vision_board.registrations set swap_pending_with = null, swap_requested_at = null, swap_started_at = null where id=p_id;
  else
    -- swap: r (paid) gives their seat to p_value, or to the person they picked on their swap page. No email is sent.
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
    update vision_board.seat_assignments set registration_id = n.id where registration_id = r.id;
    return jsonb_build_object('ok', true, 'track', r.track, 'new_id', n.id);
  end if;
  return jsonb_build_object('ok', true, 'track', r.track);
end $function$;

-- the guest picks who is taking their seat: the swap happens right away (seats move, they go to Cancelled with a note).
create or replace function vision_board.seat_swap_pick(p_id uuid, p_pid text)
 returns jsonb language plpgsql set search_path to 'vision_board','extensions','pg_catalog'
as $function$
declare s vision_board.settings; r vision_board.registrations; n vision_board.registrations; res jsonb;
begin
  select * into s from vision_board.settings where id = 1;
  select * into r from vision_board.registrations where id = p_id and track = 'paid' and status = 'paid' and swap_started_at is not null;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if coalesce(trim(p_pid), '') = '' then return jsonb_build_object('ok', false, 'error', 'no_pick'); end if;
  select * into n from vision_board.registrations where event_year = s.event_year and track = 'paid' and status = 'waitlist' and public_id::text = trim(p_pid);
  if not found then return jsonb_build_object('ok', false, 'error', 'not_on_waitlist'); end if;
  update vision_board.registrations set swap_pending_with = n.id, swap_requested_at = now() where id = r.id;
  res := vision_board.team_action(r.id, 'swap', n.id::text);
  if not coalesce((res->>'ok')::boolean, false) then return res; end if;
  return vision_board.seat_swap_page(p_id) || jsonb_build_object('new_id', n.id, 'done', true);
end $function$;


-- everyone who never paid (waitlist, not invited, expired offers) gets a random code, so codes don't show sign-up order
update vision_board.registrations set code = vision_board.random_code()
 where track = 'paid' and status in ('waitlist','not_invited','expired','cancelled') and paid_at is null and code ~ '^VB-[0-9]+$';

-- everyone on the paid track who never paid and was closed out goes back on the waitlist (once per email, and not if they already have a seat)
with c as (
  select r.id, row_number() over (partition by lower(r.email) order by r.created_at desc) rn
    from vision_board.registrations r
   where r.track = 'paid' and r.status in ('expired','cancelled') and r.paid_at is null
     and coalesce(r.notes,'') !~* 'can.?t make it'  -- people who told us they can't come stay cancelled
     and not exists (select 1 from vision_board.registrations x where x.track = 'paid' and lower(x.email) = lower(r.email) and x.status in ('paid','pending','waitlist','not_invited'))
)
update vision_board.registrations r set status = 'waitlist', hold_expires_at = null,
  offer_expired_at = case when exists (select 1 from jsonb_array_elements(coalesce(r.email_log,'[]'::jsonb)) e where e->>'kind' in ('hold','offer')) then coalesce(r.status_changed_at, now()) end,
  status_changed_at = now()
  from c where c.id = r.id and c.rn = 1;
