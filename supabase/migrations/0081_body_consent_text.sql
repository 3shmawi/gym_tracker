-- The first published consent text for measurements and progress photos
-- (docs/designs/body_consent.md §3.2). The fingerprints are the SHA-256 of
-- the screen's words as the app joins them
-- (lib/features/body/presentation/body_consent_text.dart); a test in the app
-- compares the two. A changed word is a new version in a new migration.
--
-- From here `my_body_consent` answers this version and `give_body_consent`
-- works. Published rows are never changed (append only).
insert into private.consent_texts (version, locale, sha256) values
  ('2026-12-29', 'ar', '2dd759764be79a9356dc62f1e8f837cfb82c6973ffed580e6d7435a1ab1d4a5b'),
  ('2026-12-29', 'en', 'cde87937d520dff4b368bfcca3cf411a5dd9748df9d30ab5e712e51debd48329');
