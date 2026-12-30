-- New-guest swap emails (Dec 30 2026): thank-you after the form, goodbye to the guest who passed on their seat,
-- and the swap confirmation now thanks them for paying.
update vision_board.settings set email_templates = email_templates || jsonb_build_object(
  'swap_joined', jsonb_build_object(
    'subject', 'You''re taking {swapped_with}''s seat at Vision Board Crew!',
    'heading', 'Thank you, {first_name}!',
    'body', E'Hi {first_name},\n\nThank you so much for taking {swapped_with}''s seat at Vision Board Crew 2027. You''re amazing, and we can''t wait to see you in January!\n\nOne last step: please reach out to {swapped_with} at {swap_partner_phone} and pay them for the seat ({amount}). Please do not send any payments to my team. Seats are non-refundable.\n\nOnce you''ve paid, open your seat-swap page and tap "I''ve paid". That makes the seat officially yours, and we''ll email you your confirmation and your personal event app link.\n\n[Open your seat-swap page]({swap_join_link})\n\nWith gratitude,\nJennifer'),
  'swap_goodbye', jsonb_build_object(
    'subject', 'We''ll miss you at Vision Board Crew',
    'heading', 'We''ll miss you, {first_name}',
    'body', E'Hi {first_name},\n\nWe''re so sorry you aren''t able to make it to Vision Board Crew 2027. Your seat has been passed on to {swapped_with}, so you''re all set and there''s nothing else you need to do.\n\nWe''re going to miss you this year, and we hope to see you at the next one!\n\nWith gratitude,\nJennifer'),
  'swap_confirm', (email_templates->'swap_confirm') || jsonb_build_object('body',
    replace(email_templates->'swap_confirm'->>'body',
      E'A quick note on payment: please pay {swapped_with} directly for the seat, as the two of you arranged. Please don''t send any payment to Jennifer or our team.',
      E'Thank you for taking care of payment with {swapped_with} directly. Just a reminder: please do not send any payments to my team.'))
,
  'swap_link', (email_templates->'swap_link') || jsonb_build_object('body',
    replace(email_templates->'swap_link'->>'body', E'Jennifer''s team can''t handle refunds or payments for swaps.', E'My team can''t handle refunds or payments for swaps.'))
) where id = 1 and not (email_templates ? 'swap_joined');
