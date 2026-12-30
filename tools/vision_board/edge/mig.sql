-- Third check-in: Saturday morning (paid agents, assigned seating). Each check-in also points at the agenda session whose table guests go to.
create or replace function vision_board._checkin_eligible(r vision_board.registrations, s text)
 returns boolean language sql stable set search_path to 'vision_board', 'pg_catalog' as $f$
  select r.status = 'paid' and not coalesce(r.is_host, false) and coalesce(r.track, 'paid') <> 'speaker'
    and (case s when 'friday' then coalesce(r.track, 'paid') = 'paid'
                when 'morning' then coalesce(r.track, 'paid') = 'paid'
                when 'party'  then true else false end)
$f$;
create or replace function vision_board._checkin_label(s text)
 returns text language sql immutable as $f$
  select case s when 'friday' then 'Friday arrival' when 'morning' then 'Saturday morning' when 'party' then 'Vision Board Party' end $f$;
create or replace function vision_board._checkin_sessions()
 returns table(s text, ord int) language sql immutable as $f$ values ('friday', 1), ('morning', 2), ('party', 3) $f$;

create or replace function vision_board.checkin_list(p_s text)
 returns jsonb language sql stable set search_path to 'vision_board', 'pg_catalog' as $f$
  with st as (select * from settings where id = 1),
  ppl as (
    select r.id, r.first_name, r.last_name, r.code, coalesce(r.profile_company, r.company) company, coalesce(r.track,'paid') track, r.photo_url,
           c.checked_in_at, c.method, c.gift_at, (r.event_year <> st.event_year) as test,
           (select a.table_no from seat_assignments a where a.registration_id = r.id and a.session_id = st.checkin -> p_s ->> 'item' limit 1) as table_no
    from registrations r cross join st
    left join checkins c on c.registration_id = r.id and c.session = p_s
    where (r.event_year = st.event_year or _is_test(r)) and _checkin_eligible(r, p_s)),
  real as (select * from ppl where not test)
  select jsonb_build_object('ok', true, 'session', p_s, 'label', _checkin_label(p_s),
    'open', (select _checkin_open(st, p_s) from st), 'mode', (select _checkin_mode(st, p_s) from st), 'auto_at', (select st.checkin -> p_s ->> 'auto_at' from st),
    'total', (select count(*) from real), 'checked_in', (select count(*) from real where checked_in_at is not null),
    'gifts', (select count(*) from real where gift_at is not null),
    'people', coalesce((select jsonb_agg(to_jsonb(ppl) order by test, lower(last_name), lower(first_name)) from ppl), '[]'::jsonb))
$f$;

create or replace function vision_board.checkin_mark(p_id uuid, p_s text, p_action text)
 returns jsonb language plpgsql set search_path to 'vision_board', 'pg_catalog' as $f$
declare r registrations;
begin
  select * into r from registrations where id = p_id;
  if not found or p_s not in ('friday','morning','party') then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if p_action = 'undo' then delete from checkins where registration_id = p_id and session = p_s; return jsonb_build_object('ok', true); end if;
  if not _checkin_eligible(r, p_s) and not _is_test(r) then return jsonb_build_object('ok', false, 'error', 'not_eligible'); end if;
  if p_action in ('checkin', 'gift') then
    insert into checkins (registration_id, session, method, gift_at) values (p_id, p_s, 'staff', now())
    on conflict (registration_id, session) do update set gift_at = coalesce(checkins.gift_at, now());
  elsif p_action = 'ungift' then
    update checkins set gift_at = null where registration_id = p_id and session = p_s;
  else return jsonb_build_object('ok', false, 'error', 'action'); end if;
  return jsonb_build_object('ok', true);
end $f$;

create or replace function vision_board.checkin_self(p_id uuid, p_s text, p_k text)
 returns jsonb language plpgsql set search_path to 'vision_board', 'pg_catalog' as $f$
declare r registrations; st settings; c checkins;
begin
  select * into st from settings where id = 1;
  select * into r from registrations where id = p_id;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if p_s not in ('friday','morning','party') then return jsonb_build_object('ok', false, 'error', 'bad_code'); end if;
  if coalesce(st.checkin -> p_s ->> 'key', '') = '' or p_k is distinct from st.checkin -> p_s ->> 'key' then return jsonb_build_object('ok', false, 'error', 'bad_code'); end if;
  if not _checkin_live(st, r, p_s) then return jsonb_build_object('ok', false, 'error', 'closed', 'label', _checkin_label(p_s)); end if;
  if not _checkin_eligible(r, p_s) then return jsonb_build_object('ok', false, 'error', 'not_eligible', 'label', _checkin_label(p_s), 'first_name', r.first_name); end if;
  insert into checkins (registration_id, session, method) values (p_id, p_s, 'self') on conflict do nothing;
  select * into c from checkins where registration_id = p_id and session = p_s;
  return jsonb_build_object('ok', true, 'session', p_s, 'label', _checkin_label(p_s), 'first_name', r.first_name, 'checked_in_at', c.checked_in_at, 'gift_at', c.gift_at, 'item', st.checkin -> p_s ->> 'item');
end $f$;

create or replace function vision_board.guest_checkin_state(p_id uuid)
 returns jsonb language sql stable set search_path to 'vision_board', 'pg_catalog' as $f$
  select coalesce(jsonb_agg(jsonb_build_object('session', x.s, 'label', _checkin_label(x.s), 'item', st.checkin -> x.s ->> 'item',
           'checked_in_at', c.checked_in_at, 'gift_at', c.gift_at, 'test', not _checkin_open(st, x.s)) order by x.ord), '[]'::jsonb)
  from registrations r
  cross join _checkin_sessions() as x(s, ord)
  cross join settings st
  left join checkins c on c.registration_id = r.id and c.session = x.s
  where r.id = p_id and st.id = 1 and _checkin_eligible(r, x.s) and _checkin_live(st, r, x.s)
$f$;

create or replace function vision_board.team_checkin()
 returns jsonb language sql stable set search_path to 'vision_board', 'pg_catalog' as $f$
  select jsonb_build_object('ok', true, 'pin', st.checkin_pin, 'now', now(),
    'tests', (select count(*) from checkins ch join registrations r on r.id = ch.registration_id where _is_test(r)),
    'sessions', (select jsonb_agg(jsonb_build_object('session', x.s, 'label', _checkin_label(x.s),
        'mode', _checkin_mode(st, x.s), 'open', _checkin_open(st, x.s), 'auto_at', st.checkin -> x.s ->> 'auto_at',
        'key', st.checkin -> x.s ->> 'key', 'item', st.checkin -> x.s ->> 'item',
        'total', (checkin_list(x.s) ->> 'total')::int, 'checked_in', (checkin_list(x.s) ->> 'checked_in')::int, 'gifts', (checkin_list(x.s) ->> 'gifts')::int) order by x.ord)
      from _checkin_sessions() as x(s, ord)))
  from settings st where st.id = 1
$f$;

create or replace function vision_board.team_checkin_save(p jsonb)
 returns jsonb language plpgsql set search_path to 'vision_board', 'extensions', 'pg_catalog' as $f$
declare st settings; c jsonb; s text; m text; t timestamptz;
begin
  select * into st from settings where id = 1 for update;
  c := coalesce(st.checkin, '{}'::jsonb);
  foreach s in array array['friday','morning','party'] loop
    if not c ? s then c := jsonb_set(c, array[s], '{}'::jsonb, true); end if;
    m := p ->> (s || '_mode');
    if m is null and p ? (s || '_open') then m := case when (p ->> (s || '_open'))::boolean then 'on' when coalesce((p ->> (s || '_test'))::boolean, false) then 'test' else 'off' end; end if;
    if m is not null then
      if m not in ('auto','on','test','off') then return jsonb_build_object('ok', false, 'error', 'mode'); end if;
      c := jsonb_set(c, array[s, 'mode'], to_jsonb(m), true);
    end if;
    if nullif(p ->> (s || '_auto_at'), '') is not null then
      begin t := (p ->> (s || '_auto_at'))::timestamptz; exception when others then return jsonb_build_object('ok', false, 'error', 'time'); end;
      c := jsonb_set(c, array[s, 'auto_at'], to_jsonb(to_char(t at time zone 'America/Phoenix', 'YYYY-MM-DD"T"HH24:MI:SS') || '-07:00'), true);
    end if;
    if p ? (s || '_item') then c := jsonb_set(c, array[s, 'item'], to_jsonb(coalesce(p ->> (s || '_item'), '')), true); end if;
    if coalesce((p ->> (s || '_rotate'))::boolean, false) or coalesce(c -> s ->> 'key', '') = '' then
      c := jsonb_set(c, array[s, 'key'], to_jsonb(encode(gen_random_bytes(9), 'hex')), true); end if;
  end loop;
  if p ? 'pin' then
    if coalesce(p ->> 'pin', '') !~ '^\d{4,8}$' then return jsonb_build_object('ok', false, 'error', 'pin'); end if;
    update settings set checkin_pin = p ->> 'pin' where id = 1;
  end if;
  if coalesce((p ->> 'clear_tests')::boolean, false) then
    delete from checkins ch using registrations r where r.id = ch.registration_id and _is_test(r);
  end if;
  update settings set checkin = c, updated_at = now() where id = 1;
  return team_checkin();
end $f$;

-- set up Saturday morning (auto at 8:45am Arizona, 15 min before the 9:00 session) and link each check-in to its seated session; existing keys stay
update vision_board.settings set checkin = checkin
  || jsonb_build_object('morning', coalesce(checkin -> 'morning', '{}'::jsonb) || jsonb_build_object('mode', 'auto', 'auto_at', '2027-01-09T08:45:00-07:00', 'key', encode(extensions.gen_random_bytes(9), 'hex'), 'item', '3170799e-ee7f-4b69-af81-a354bf973a08'))
  || jsonb_build_object('friday', checkin -> 'friday' || jsonb_build_object('item', 'fea09ecb-56e3-4dd9-a502-52cdfe0b3dab'))
  || jsonb_build_object('party', checkin -> 'party' || jsonb_build_object('item', 'be7e5727-98d4-4beb-be83-588b6fa55289'))
where id = 1 and not (checkin ? 'morning');
