# Padel Elite — Supabase Setup (do this in the CLIENT's Supabase)

You can do all of this now, in parallel, while the portal UI is being built.
Log into Supabase with the **client's Gmail**, open the Padel Elite project.

---

## Step 1 — Run the schema
1. Left sidebar → **SQL Editor** → **New query**
2. Open `supabase/schema.sql`, copy everything, paste, click **Run**.
3. You should see "Success". This creates all tables, security rules, the
   pricing/discount/payment seed data, and both courts (Royals & Kings).

## Step 2 — Create the owner login
1. Left sidebar → **Authentication** → **Users** → **Add user** → **Create new user**
2. Email: `elitemanagement369@gmail.com`
3. Set a password (give this to the owner). Tick "Auto Confirm User".
4. Go back to **SQL Editor**, new query, run this to make them the owner:
   ```sql
   insert into staff (id, email, role)
   select id, email, 'owner' from auth.users
   where email = 'elitemanagement369@gmail.com';
   ```

### Adding staff later (they see bookings but NOT revenue)
For each staff member: Authentication → Add user (email + password), then:
```sql
insert into staff (id, email, role)
select id, email, 'staff' from auth.users
where email = 'STAFF_EMAIL_HERE';
```

## Step 3 — Create the screenshots bucket
1. Left sidebar → **Storage** → **New bucket**
2. Name it exactly: `screenshots`
3. **Public bucket: OFF** (leave it private — these are payment proofs)
4. Create.
5. Go to **SQL Editor**, run the contents of `supabase/storage_policies.sql`.

## Step 4 — Grab your API keys (for Netlify later)
1. Left sidebar → **Project Settings** (gear) → **API**
2. Copy two things and keep them safe:
   - **Project URL**  (looks like `https://xxxxx.supabase.co`)
   - **anon / public key**  (a long string)
3. These go into Netlify as `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`
   when we deploy. (The anon key is safe to expose — the security rules
   protect the data regardless.)

## Step 5 — (Later) Email function
The confirmation-email Edge Function + Resend key comes as a separate step
once you've made a Resend account. Not needed to test bookings.

---

## Quick sanity check
After Steps 1–3, run this in SQL Editor — you should see 2 courts, 2 pricing
rows, 1 discount card, 1 payment account:
```sql
select 'courts' t, count(*) from courts
union all select 'pricing', count(*) from pricing
union all select 'cards', count(*) from discount_cards
union all select 'accounts', count(*) from payment_accounts;
```

That's the whole database side. Once keys are in hand (Step 4), we deploy.
