# Snow Route Tracker

Mobile snow-removal route tracker with optional team syncing. Without cloud configuration, the app continues to work locally in the browser as before. With Supabase configured, invited team members share the route and the administrator can see opted-in workers' recent positions during an active workday.

## Set up private team sync and GPS

The GitHub Pages site is public, but customer and location data must only be stored in Supabase behind the supplied row-level security policies.

1. Create a Supabase project at [supabase.com](https://supabase.com/).
2. In **Authentication → Settings**, turn off public sign-ups before adding accounts. The database only enrolls invited users, but disabling public sign-ups prevents strangers from creating unused accounts.
3. Set the Supabase Auth **Site URL** to `https://stevendmytriw84-netizen.github.io/snow-route-tracker/` so invitation links return to the app.
4. In **SQL Editor**, run the full script in [`supabase/schema.sql`](supabase/schema.sql).
5. In SQL Editor, add your existing Supabase account as the team administrator. Replace the email below with the account you use to sign in:

   ```sql
   insert into public.team_members (user_id, display_name, role)
   select id, split_part(email, '@', 1), 'admin'
   from auth.users
   where lower(email) = lower('you@example.com')
   on conflict (user_id) do update set role = 'admin';
   ```

   The query should insert or update one row. If it reports zero rows, check that the email matches **Authentication → Users**.
6. In **Project Settings → API**, copy the Project URL and the public `anon` key (or publishable key). Put them in `config.js`:

   ```js
   window.SNOW_ROUTE_CONFIG = {
     supabaseUrl: "https://YOUR-PROJECT-REF.supabase.co",
     supabaseAnonKey: "YOUR-PUBLIC-ANON-OR-PUBLISHABLE-KEY"
   };
   ```

   `config.js` is delivered to browsers and is public. **Never put a `service_role` or secret key in this file.** The app relies on database row-level security; do not disable it.

7. Invite each worker individually from **Authentication → Users**; the trigger adds each invited account with the worker role. Never share one login between people.
8. The app config is already published for this Supabase project. Open the app URL and sign in; the administrator can choose to import the existing browser-local customer list into the shared route.
9. Invitees open the same app URL and sign in with their invited account. On their phone, they start the workday and explicitly check **Share my live location**; the browser will also ask for location permission. They can stop sharing at any time by unchecking it.

## Privacy and tracking behavior

- Location sharing is off by default and requires both an active workday and the worker's explicit opt-in.
- The app requests a new position about every 15 seconds while the page is open and visible. Sharing pauses during a rest break or when the app is backgrounded, and is cleared when the worker opts out, ends the workday, or signs out.
- The admin view hides positions more than one minute old. Mobile browsers may suspend location updates when the app is backgrounded or the phone is locked; workers should keep the app open for reliable updates.
- The database stores only each worker's latest position, not a location trail. An abruptly closed or offline device may leave its last position stored until the worker reconnects and stops sharing; the admin UI labels old positions as stale and doesn't show them as live.
- Invited members can see the shared route and update job status. Only administrators can add, edit, or delete customer records. The project owner controls invitations and can revoke access in Supabase Authentication.
- If you have existing local customers, export a backup before enabling team sync. The first admin sign-in offers to upload the current device's customer list if the shared route is empty.

## Open the app

https://stevendmytriw84-netizen.github.io/snow-route-tracker/
