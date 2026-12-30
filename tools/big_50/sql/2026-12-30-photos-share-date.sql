-- Main photo, venue photo, link preview (photo + blurb) and the real start/end become editable on Jennifer's team page.
-- Blank photo = the built-in picture in /big-50.
alter table big_50.settings
  add column if not exists hero_photo text not null default '',
  add column if not exists venue_photo text not null default '',
  add column if not exists share_photo text not null default '',
  add column if not exists share_text text not null default 'You''re invited! Tap for the party details and to RSVP.';

do $do$
declare d text;
begin
  d := pg_get_functiondef('big_50._party()'::regprocedure);
  if position('''hero_photo''' in d) = 0 then
    if position('''gallery'', gallery,' in d) = 0 then raise exception '_party changed'; end if;
    execute replace(d, '''gallery'', gallery,', '''gallery'', gallery, ''hero_photo'', hero_photo, ''venue_photo'', venue_photo, ''share_photo'', share_photo, ''share_text'', share_text,');
  end if;
  d := pg_get_functiondef('big_50.team_settings_save(jsonb)'::regprocedure);
  if position('''hero_photo''' in d) = 0 then
    if position('gallery = coalesce(p->''gallery'', gallery),' in d) = 0 then raise exception 'team_settings_save changed'; end if;
    execute replace(d, 'gallery = coalesce(p->''gallery'', gallery),', 'gallery = coalesce(p->''gallery'', gallery),
    hero_photo = coalesce(p->>''hero_photo'', hero_photo), venue_photo = coalesce(p->>''venue_photo'', venue_photo),
    share_photo = coalesce(p->>''share_photo'', share_photo), share_text = coalesce(nullif(left(p->>''share_text'', 200), ''''), share_text),
    starts_at = coalesce((p->>''starts_at'')::timestamptz, starts_at), ends_at = coalesce((p->>''ends_at'')::timestamptz, ends_at),');
  end if;
end $do$;
