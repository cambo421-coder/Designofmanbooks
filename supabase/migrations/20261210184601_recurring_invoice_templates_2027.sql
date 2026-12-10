-- =====================================================================
-- Recurring invoice templates for the current clients, from January 2027.
--
-- 1. generate_due_recurring_invoices() learns a {Month YYYY} placeholder
--    in the template description (filled from the service period) and
--    checks for an existing invoice before inserting, so a re-run never
--    burns a number from the gapless counter.
-- 2. Eight new templates, matched to contacts BY NAME. The migration
--    fails loudly if any name does not match exactly one active contact.
--    The old templates stay inactive and untouched.
-- Nothing here generates an invoice.
-- =====================================================================

create or replace function generate_due_recurring_invoices(
  p_through date default current_date,
  p_recurring_id uuid default null
)
returns setof uuid
language plpgsql
set search_path to 'public'
as $function$
declare
  r record; v_next date; v_period_start date; v_period_end date;
  v_invoice uuid; v_ar uuid; v_desc text;
begin
  select id into v_ar from accounts where code = '1200' limit 1;

  for r in
    select * from recurring_invoices
     where is_active and next_run_date <= p_through
       and (p_recurring_id is null or id = p_recurring_id)
     order by next_run_date
  loop
    v_next := r.next_run_date;
    while v_next <= p_through and (r.end_date is null or v_next <= r.end_date) loop
      if r.bill_in_advance then
        v_period_start := v_next;
        v_period_end   := add_frequency(v_next, r.frequency, r.interval_count) - 1;
      else
        v_period_start := add_frequency(v_next, r.frequency, -r.interval_count);
        v_period_end   := v_next - 1;
      end if;

      -- Skip periods that already have an invoice BEFORE inserting, so the
      -- BEFORE INSERT numbering trigger never fires for a conflicting row.
      if not exists (
        select 1 from invoices
         where recurring_id = r.id and service_period_start = v_period_start
      ) then
        -- "{Month YYYY} retainer" -> "January 2027 retainer"
        v_desc := replace(coalesce(r.description, r.name),
                          '{Month YYYY}', to_char(v_period_start, 'FMMonth YYYY'));

        insert into invoices (
          contact_id, issue_date, due_date, status, terms, memo,
          ar_account_id, recurring_id, service_period_start, service_period_end,
          tax_state, tax_county, state_tax_rate, surtax_rate, invoice_type)
        values (
          r.contact_id, v_next, v_next + r.net_days, 'draft', r.terms, r.memo,
          coalesce(r.ar_account_id, v_ar), r.id, v_period_start, v_period_end,
          'FL', r.tax_county, r.state_tax_rate, r.surtax_rate, r.invoice_type)
        on conflict (recurring_id, service_period_start)
          where recurring_id is not null do nothing
        returning id into v_invoice;

        if v_invoice is not null then
          insert into invoice_lines (
            invoice_id, description, quantity, unit_price, amount,
            income_account_id, line_no, tax_treatment)
          values (
            v_invoice, v_desc, 1, r.amount, r.amount,
            r.income_account_id, 0, r.tax_treatment);
          perform recalc_invoice_totals(v_invoice);
          return next v_invoice;
        end if;
      end if;

      v_next := add_frequency(v_next, r.frequency, r.interval_count);
    end loop;

    update recurring_invoices
       set next_run_date = v_next, last_run_date = p_through
     where id = r.id;
  end loop;
end;
$function$;

-- ---------------------------------------------------------------------
-- Templates. Monthly, billed in advance, issued on the 1st, due on the
-- 20th (net 19), income 4010, nontaxable service, first run 2027-01-01.
-- ---------------------------------------------------------------------
do $$
declare
  v_income uuid;
  v_missing text[];
  v_dupes text[];
  v_existing int;
  v_rows constant jsonb := '[
    {"client":"RegenOrtho Palm Beach",                        "amount":1000, "description":"{Month YYYY} retainer"},
    {"client":"Abacoa Podiatry & Leg Vein Center",            "amount":750,  "description":"{Month YYYY} retainer"},
    {"client":"Elite Sports Medicine & Orthopaedics",         "amount":750,  "description":"{Month YYYY} retainer"},
    {"client":"Legacy Medical Concierge",                     "amount":750,  "description":"{Month YYYY} retainer"},
    {"client":"Legends Radio (Robinson Entertainment / CSB)", "amount":750,  "description":"{Month YYYY}: site, social media, listener newsletter"},
    {"client":"Preferred Life Care",                          "amount":500,  "description":"{Month YYYY} retainer"},
    {"client":"IV League",                                    "amount":500,  "description":"{Month YYYY} retainer"},
    {"client":"Real Solutions Home Care",                     "amount":500,  "description":"{Month YYYY} retainer"}
  ]'::jsonb;
begin
  select id into v_income from accounts where code = '4010';
  if v_income is null then
    raise exception 'Income account 4010 not found';
  end if;

  -- Every client name must match exactly one active contact.
  select array_agg(t->>'client') into v_missing
    from jsonb_array_elements(v_rows) t
   where not exists (select 1 from contacts c where c.name = t->>'client' and c.is_active);
  if v_missing is not null then
    raise exception 'recurring_invoice_templates_2027: no active contact named %', v_missing;
  end if;

  select array_agg(t->>'client') into v_dupes
    from jsonb_array_elements(v_rows) t
   where (select count(*) from contacts c where c.name = t->>'client' and c.is_active) > 1;
  if v_dupes is not null then
    raise exception 'recurring_invoice_templates_2027: more than one active contact named %', v_dupes;
  end if;

  -- Re-runnable: do nothing if these templates already exist.
  select count(*) into v_existing
    from recurring_invoices ri
    join contacts c on c.id = ri.contact_id
   where ri.is_active and ri.start_date = date '2027-01-01'
     and c.name in (select t->>'client' from jsonb_array_elements(v_rows) t);
  if v_existing > 0 then
    raise notice 'recurring_invoice_templates_2027: % template(s) already present, nothing inserted', v_existing;
    return;
  end if;

  insert into recurring_invoices (
    contact_id, name, description, amount, income_account_id,
    frequency, interval_count, bill_in_advance, net_days,
    start_date, next_run_date, tax_treatment, invoice_type, is_active)
  select c.id,
         c.name || ' monthly retainer',
         t->>'description',
         (t->>'amount')::numeric,
         v_income,
         'monthly', 1, true, 19,
         date '2027-01-01', date '2027-01-01',
         'nontaxable_service', 'monthly', true
    from jsonb_array_elements(v_rows) t
    join contacts c on c.name = t->>'client' and c.is_active;

  raise notice 'recurring_invoice_templates_2027: inserted % templates', jsonb_array_length(v_rows);
end $$;
