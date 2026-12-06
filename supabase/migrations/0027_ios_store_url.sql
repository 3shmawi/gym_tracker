-- The app is live on the App Store (id 6829371666). Point the update dialog's
-- iOS store link at the real listing. 0001 is left as it was (already applied
-- migrations are never edited); 0004 did the same for Android.
update public.app_versions
set store_url = 'https://apps.apple.com/app/id6829371666',
    updated_at = now()
where platform = 'ios'
  and store_url like '%YOUR_APP_ID%';
