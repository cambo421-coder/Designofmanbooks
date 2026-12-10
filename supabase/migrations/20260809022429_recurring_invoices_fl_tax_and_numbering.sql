-- recurring_invoices_fl_tax_and_numbering (applied to production as version 20260809022429).
-- Recovered verbatim from supabase_migrations.schema_migrations on 2026-12-10;
-- the original file was lost with the repository.

-- =====================================================================
-- Recurring invoices, Florida sales-tax classification,
-- gapless invoice numbering, and a send audit trail. Purely additive.
-- =====================================================================

do $$ begin
  create type tax_treatment as enum (
    'nontaxable_service',
    'taxable_tangible',
    'advertising_materials_exempt',
    'resale_certificate',
    'out_of_state'
  );
exception when duplicate_object then null; end $$;

alter table invoice_lines
  add column if not exists tax_treatment tax_treatment not null default 'nontaxable_service',
  add column if not exists tax_amount    numeric       not null default 0,
  add column if not exists tax_note      text;

comment on column invoice_lines.tax_treatment is
  'Why this line is or is not subject to Florida sales tax. Default assumes an electronically delivered service, which Florida does not tax. Set to taxable_tangible when the line includes tangible personal property.';

alter table invoices
  add column if not exists tax_total            numeric not null default 0,
  add column if not exists tax_state            text    not null default 'FL',
  add column if not exists tax_county           text,
  add column if not exists state_tax_rate       numeric not null default 0,
  add column if not exists surtax_rate          numeric not null default 0,
  add column if not exists service_period_start date,
  add column if not exists service_period_end   date,
  add column if not exists pdf_url              text,
  add column if not exists sent_at              timestamptz,
  add column if not exists recurring_id         uuid;

comment on column invoices.surtax_rate is
  'County discretionary sales surtax, as a percentage. Florida is destination-based: use the county where the customer receives the goods.';

create or replace function recalc_invoice_totals(p_invoice uuid)
returns void language plpgsql set search_path to 'public' as $function$
declare v_rate numeric; v_sub numeric; v_tax numeric;
begin
  select coalesce(state_tax_rate,0) + coalesce(surtax_rate,0) into v_rate
    from invoices where id = p_invoice;
  update invoice_lines l
     set tax_amount = case when l.tax_treatment = 'taxable_tangible'
                           then round(l.amount * v_rate / 100.0, 2) else 0 end
   where l.invoice_id = p_invoice;
  select coalesce(sum(amount),0), coalesce(sum(tax_amount),0) into v_sub, v_tax
    from invoice_lines where invoice_id = p_invoice;
  update invoices set subtotal = v_sub, tax_total = v_tax, total = v_sub + v_tax
   where id = p_invoice;
end;
$function$;

create table if not exists invoice_number_counters (
  year int primary key,
  last_number int not null default 0
);
alter table invoice_number_counters enable row level security;
do $$ begin
  create policy invoice_number_counters_all on invoice_number_counters
    for all to authenticated using (true) with check (true);
exception when duplicate_object then null; end $$;

create or replace function next_invoice_number(p_year int default null)
returns text language plpgsql set search_path to 'public' as $function$
declare v_year int := coalesce(p_year, extract(year from current_date)::int); v_n int;
begin
  insert into invoice_number_counters (year) values (v_year)
    on conflict (year) do nothing;
  update invoice_number_counters set last_number = last_number + 1
   where year = v_year returning last_number into v_n;
  return 'INV-' || v_year || '-' || lpad(v_n::text, 4, '0');
end;
$function$;

create or replace function invoices_assign_number()
returns trigger language plpgsql set search_path to 'public' as $function$
begin
  if new.number is null or new.number = '' then
    new.number := next_invoice_number(
      extract(year from coalesce(new.issue_date, current_date))::int);
  end if;
  return new;
end;
$function$;

drop trigger if exists trg_invoices_assign_number on invoices;
create trigger trg_invoices_assign_number
  before insert on invoices
  for each row execute function invoices_assign_number();

create table if not exists recurring_invoices (
  id                uuid primary key default gen_random_uuid(),
  contact_id        uuid not null references contacts(id),
  name              text not null,
  description       text,
  amount            numeric not null check (amount > 0),
  income_account_id uuid not null references accounts(id),
  ar_account_id     uuid references accounts(id),
  frequency         recurrence_frequency not null default 'monthly',
  interval_count    int  not null default 1,
  bill_in_advance   boolean not null default true,
  net_days          int  not null default 15,
  start_date        date not null default current_date,
  next_run_date     date not null default current_date,
  end_date          date,
  last_run_date     date,
  tax_treatment     tax_treatment not null default 'nontaxable_service',
  state_tax_rate    numeric not null default 0,
  surtax_rate       numeric not null default 0,
  tax_county        text,
  terms             text,
  memo              text,
  is_active         boolean not null default true,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

comment on table recurring_invoices is
  'Templates for repeating revenue. generate_due_recurring_invoices() turns these into draft invoices; nothing is sent or posted automatically.';

do $$ begin
  alter table invoices
    add constraint invoices_recurring_id_fkey
    foreign key (recurring_id) references recurring_invoices(id);
exception when duplicate_object then null; end $$;

create unique index if not exists invoices_recurring_period_uniq
  on invoices (recurring_id, service_period_start)
  where recurring_id is not null;

alter table recurring_invoices enable row level security;
do $$ begin
  create policy recurring_invoices_all on recurring_invoices
    for all to authenticated using (true) with check (true);
exception when duplicate_object then null; end $$;

drop trigger if exists trg_recurring_invoices_updated on recurring_invoices;
create trigger trg_recurring_invoices_updated
  before update on recurring_invoices
  for each row execute function set_updated_at();

create or replace function generate_due_recurring_invoices(
  p_through date default current_date,
  p_recurring_id uuid default null
)
returns setof uuid language plpgsql set search_path to 'public' as $function$
declare
  r record; v_next date; v_period_end date; v_invoice uuid; v_ar uuid;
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
      v_period_end := add_frequency(v_next, r.frequency, r.interval_count) - 1;

      insert into invoices (
        contact_id, issue_date, due_date, status, terms, memo,
        ar_account_id, recurring_id, service_period_start, service_period_end,
        tax_state, tax_county, state_tax_rate, surtax_rate)
      values (
        r.contact_id, v_next, v_next + r.net_days, 'draft', r.terms, r.memo,
        coalesce(r.ar_account_id, v_ar), r.id,
        case when r.bill_in_advance then v_next
             else add_frequency(v_next, r.frequency, -r.interval_count) end,
        case when r.bill_in_advance then v_period_end else v_next - 1 end,
        'FL', r.tax_county, r.state_tax_rate, r.surtax_rate)
      on conflict (recurring_id, service_period_start)
        where recurring_id is not null do nothing
      returning id into v_invoice;

      if v_invoice is not null then
        insert into invoice_lines (
          invoice_id, description, quantity, unit_price, amount,
          income_account_id, line_no, tax_treatment)
        values (
          v_invoice, coalesce(r.description, r.name), 1, r.amount, r.amount,
          r.income_account_id, 0, r.tax_treatment);
        perform recalc_invoice_totals(v_invoice);
        return next v_invoice;
      end if;

      v_next := add_frequency(v_next, r.frequency, r.interval_count);
    end loop;

    update recurring_invoices
       set next_run_date = v_next, last_run_date = p_through
     where id = r.id;
  end loop;
end;
$function$;

create or replace function post_invoice(p_invoice uuid)
returns uuid language plpgsql set search_path to 'public' as $function$
declare v_inv record; v_lines jsonb; v_je uuid; v_ar uuid; v_tax_acct uuid;
begin
  perform recalc_invoice_totals(p_invoice);
  select * into v_inv from invoices where id = p_invoice;

  if v_inv.journal_entry_id is not null then
    return v_inv.journal_entry_id;
  end if;
  if v_inv.status = 'void' then
    raise exception 'Cannot post a void invoice';
  end if;

  select coalesce(v_inv.ar_account_id, (select id from accounts where code='1200')) into v_ar;
  select id into v_tax_acct from accounts where code = '2300' limit 1;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_ar, 'debit', v_inv.total, 'credit', 0,
                       'memo', 'Invoice ' || v_inv.number));

  select v_lines || coalesce(jsonb_agg(
           jsonb_build_object('account_id', income_account_id, 'debit', 0,
                              'credit', sum_amount, 'memo', 'Invoice ' || v_inv.number)
         ), '[]'::jsonb)
    into v_lines
    from (select income_account_id, sum(amount) as sum_amount
            from invoice_lines
           where invoice_id = p_invoice and income_account_id is not null
           group by income_account_id) s;

  if coalesce(v_inv.tax_total, 0) > 0 and v_tax_acct is not null then
    v_lines := v_lines || jsonb_build_object(
      'account_id', v_tax_acct, 'debit', 0, 'credit', v_inv.tax_total,
      'memo', 'FL sales tax on ' || v_inv.number);
  end if;

  v_je := create_journal_entry(v_inv.issue_date, 'Invoice ' || v_inv.number,
                               v_lines, 'invoice', p_invoice, v_inv.number);

  update invoices
     set journal_entry_id = v_je,
         status = case when status = 'draft' then 'open' else status end
   where id = p_invoice;

  return v_je;
end;
$function$;

create table if not exists invoice_sends (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references invoices(id) on delete cascade,
  to_email text not null,
  cc_email text,
  subject text,
  provider text,
  provider_message_id text,
  status text not null default 'queued',
  error text,
  pdf_url text,
  sent_at timestamptz not null default now()
);
create index if not exists invoice_sends_invoice_idx on invoice_sends (invoice_id, sent_at desc);
alter table invoice_sends enable row level security;
do $$ begin
  create policy invoice_sends_all on invoice_sends
    for all to authenticated using (true) with check (true);
exception when duplicate_object then null; end $$;

update company_settings set tax_state = 'FL' where id = 1 and tax_state = 'US';
