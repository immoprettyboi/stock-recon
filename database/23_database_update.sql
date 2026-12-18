-- Stock Recon database update 23: instant sale messages from Takealot (webhooks)
-- Run once in Supabase: SQL Editor -> New query -> paste all of this -> Run. Safe to run again.
--
-- Takealot can call an address the moment an order is placed or a sale's status changes, well before the sale shows on
-- the Seller Portal's sales list. This update makes that address. Each message is only stored here; the server reads it
-- a few seconds later, sends the phone notification and checks the details against Takealot.

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.takealot_events (
  id          bigint generated always as identity primary key,
  received_at timestamptz not null default now(),
  event       text,
  delivery    text,
  signature   text,
  sig_ok      boolean,            -- null: no signing secret saved, so it could not be checked
  payload     json not null,
  handled_at  timestamptz,
  note        text
);
create unique index if not exists takealot_events_delivery on public.takealot_events (delivery) where delivery is not null;
create index if not exists takealot_events_open on public.takealot_events (id) where handled_at is null;
alter table public.takealot_events enable row level security;
drop policy if exists "signed-in people can read" on public.takealot_events;
create policy "signed-in people can read" on public.takealot_events for select to authenticated using (true);

-- settings nobody can read from the app or the internet (no policies): only the server and the function below
create table if not exists public.private_settings (key text primary key, value text);
alter table public.private_settings enable row level security;

create or replace function public.takealot_webhook(json) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  h      json := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::json;
  body   text := $1::text;
  sig    text := lower(regexp_replace(coalesce(h->>'x-takealot-signature', ''), '^sha\d+=', '', 'i'));
  secret text;
  ok     boolean;
begin
  if length(body) > 30000 then return json_build_object('ok', true); end if;
  -- never more than 120 messages a minute, whoever is calling
  if (select count(*) from takealot_events where received_at > now() - interval '1 minute') >= 120 then
    return json_build_object('ok', true);
  end if;
  select value into secret from private_settings where key = 'takealot_webhook_secret';
  if coalesce(secret, '') <> '' then
    ok := sig <> '' and sig in (encode(hmac(body, secret, 'sha256'), 'hex'),
                                encode(hmac(body, secret, 'sha1'), 'hex'),
                                encode(hmac(body, secret, 'sha512'), 'hex'));
  end if;
  insert into takealot_events (event, delivery, signature, sig_ok, payload)
  values (left(h->>'x-takealot-event', 80), nullif(left(h->>'x-takealot-delivery', 80), ''), left(sig, 140), ok, $1)
  on conflict (delivery) where delivery is not null do nothing;
  return json_build_object('ok', true);
end $$;
revoke all on function public.takealot_webhook(json) from public;
grant execute on function public.takealot_webhook(json) to anon, authenticated;

select 'Update 23 done: the webhook address is ready' as result;
