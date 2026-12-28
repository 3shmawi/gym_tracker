-- Publishes the pilot terms for gyms and coaches (website/gym-terms.html), which
-- opens "Add gym or coach" in the owner console (0078) and the two boxes an
-- invited owner ticks (0077). MERGING THIS PUBLISHES THEM: the owner reads the
-- page first.
--
-- The version is the page's "Last updated" date. A changed text needs a new
-- date there and a new row in a new migration; a row is never edited.
--
-- To undo: a version can't be taken back. Turn off the `add_place` route.
insert into private.gym_terms (version) values ('2026-12-28');
