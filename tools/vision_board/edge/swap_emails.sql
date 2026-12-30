-- Seat-swap email wording (Dec 30 2026). Editable later under Email templates.
update vision_board.settings set email_templates = email_templates || jsonb_build_object(
  'swap_link', jsonb_build_object(
    'subject', 'Passing on your Vision Board Crew seat',
    'heading', 'Passing on your seat',
    'body', E'Hi {first_name},\n\nWe''re so sorry you can''t make it to Vision Board Crew 2027! Seats are non-refundable, but you''re welcome to pass yours to another agent on our waitlist.\n\n[Open your seat-swap page]({swap_link})\n\nOn that page you''ll find everyone on the waitlist with their phone number. Reach out to anyone by text or call to see who''s available and would like your seat. You and the person taking your seat are responsible for coordinating the swap and the payment between yourselves. Jennifer''s team can''t handle refunds or payments for swaps.\n\nOnce you''ve agreed, come back to the page and tap "I swapped with…" on their card. Their seat is confirmed right away, and we''ll email them everything they need.\n\nWith gratitude,\nJennifer'),
  'swap_confirm', jsonb_build_object(
    'subject', 'You''re in! Your Vision Board Crew 2027 seat is confirmed',
    'heading', 'Your seat is confirmed',
    'body', E'Hi {first_name},\n\nGreat news: {swapped_with} has passed their seat at Vision Board Crew 2027 to you, and you''re officially confirmed!\n\nA quick note on payment: please pay {swapped_with} directly for the seat, as the two of you arranged. Please don''t send any payment to Jennifer or our team.\n\nYour personal event app has the schedule, venue details, your table, the Crew list and Chat:\n\n[Open your event app]({agenda_link})\n\nSave that link, or add it to your home screen, so it''s handy during the event. Your code is {code}.\n\nWe can''t wait to see you in January!\n\nWith gratitude,\nJennifer')
) where id = 1 and not (email_templates ? 'swap_link');
