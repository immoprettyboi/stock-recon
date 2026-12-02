-- =============================================================
-- Stock Recon: update 22 (change log: every change a person makes in the app is recorded)
-- Paste into Supabase > SQL Editor > New query > Run
-- Safe to run more than once. If anything in here ever fails, the change itself still saves.
--
-- Update 20 already records stock units, expenses and supplier payments. This adds: Price fighter rules,
-- Takealot products, stock adjustments, lead-time stock, barcodes, Takealot recons and claims, shipments,
-- sales (matching by hand) and app settings. On these extra tables only changes made by a signed-in person are
-- kept (the sync touches them every minute); stock units, expenses and supplier payments keep the server's changes too.
-- =============================================================

create index if not exists audit_log_at_idx on public.audit_log(at desc);

create or replace function public.stockrecon_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  ch jsonb;
  who text;
  r jsonb;
begin
  begin
    who := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'email', 'server');
    if who = 'server' and tg_nargs > 0 and tg_argv[0] = 'people' then
      if tg_op = 'DELETE' then return old; end if;
      return new;
    end if;
    if tg_op = 'UPDATE' then
      select jsonb_object_agg(o.key, jsonb_build_array(o.value, n.value)) into ch
        from jsonb_each(to_jsonb(old)) o join jsonb_each(to_jsonb(new)) n using (key)
       where o.value is distinct from n.value and o.key not in ('updated_at', 'raw', 'last_checked', 'last_seen');
      if ch is null then return new; end if;
      r := to_jsonb(new);
    elsif tg_op = 'INSERT' then
      r := to_jsonb(new); ch := r - 'raw';
    else
      r := to_jsonb(old); ch := r - 'raw';
    end if;
    -- settings that hold a key or password are recorded as "changed", never with their contents
    if tg_table_name = 'app_state' and (r ->> 'key') ilike 'pudo%' then
      ch := jsonb_build_object('value', jsonb_build_array('(hidden)', '(hidden)'));
    end if;
    insert into public.audit_log(tbl, row_id, action, who, changes)
    values (tg_table_name, coalesce(r ->> 'id', r ->> 'sku', r ->> 'key', r ->> 'order_id', r ->> 'po', r ->> 'code'), lower(tg_op), who, ch);
  exception when others then
    null;                            -- never block the real change
  end;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['price_rules','products','stock_adjustments','leadtime_requests','barcodes',
                           'takealot_recons','takealot_pos','takealot_sales','app_state','courier_shipments'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop trigger if exists stockrecon_audit on public.%I', t);
      execute format('create trigger stockrecon_audit after insert or update or delete on public.%I
                        for each row execute function public.stockrecon_audit(''people'')', t);
    end if;
  end loop;
end $$;

select 'ok' as done;
