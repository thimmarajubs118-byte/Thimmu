# Center Desk (Flask + Supabase)

## Setup
1. supabase.com: create a project. SQL Editor: paste all of `schema.sql`, Run once on the empty project.
2. Your project URL and publishable key are already in `app.py`. No environment variables are needed.
3. Push this folder to GitHub.
4. Import it in Vercel and deploy. `app.py` must be at the root.
5. Check `/api/health` shows `"database": true`.
6. Register in the app, then make yourself admin in the SQL Editor:
   update profiles set role='admin' where id=(select id from auth.users where email='you@example.com');
   Log out and log in again.

## Local run
pip install -r requirements.txt; flask --app app run
Tests: python test_app.py

## Limits
- WhatsApp notices open a prefilled message; a person presses Send.
- Backup: the Supabase free plan may not include automatic backups. Export with `supabase db dump` regularly.
- No password reset, no editing or deleting payments, no deleting user accounts from the app, no pagination.
- Sessions expire after about an hour; log in again.
