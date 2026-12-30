-- Invite-page banner phrases and the three "vibe" boxes become editable on Jennifer's team page.
alter table big_50.settings
  add column if not exists banner jsonb not null default '["Lite bites","Bubbles & bevvies","Dancing all night","Good vibes only","Cheers to 50"]'::jsonb,
  add column if not exists vibe jsonb not null default '[{"title":"Lite bites","text":"Bites to keep you going all night."},{"title":"Bubbles & bevvies","text":"Glasses up. Refills on repeat."},{"title":"Dancing","text":"Bring your dancing shoes."}]'::jsonb;

-- Patch the two functions in place so their language, security and search_path stay as they are.
do $do$
declare d text;
begin
  d := pg_get_functiondef('big_50._party()'::regprocedure);
  if position('''banner''' in d) = 0 then
    if position('''details'', details,' in d) = 0 then raise exception '_party changed'; end if;
    execute replace(d, '''details'', details,', '''details'', details, ''banner'', banner, ''vibe'', vibe,');
  end if;
  d := pg_get_functiondef('big_50.team_settings_save(jsonb)'::regprocedure);
  if position('''banner''' in d) = 0 then
    if position('hotels = coalesce(p->''hotels'', hotels),' in d) = 0 then raise exception 'team_settings_save changed'; end if;
    execute replace(d, 'hotels = coalesce(p->''hotels'', hotels),', 'banner = coalesce(p->''banner'', banner), vibe = coalesce(p->''vibe'', vibe), hotels = coalesce(p->''hotels'', hotels),');
  end if;
end $do$;
