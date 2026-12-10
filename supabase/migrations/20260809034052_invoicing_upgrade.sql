-- invoicing_upgrade (applied to production as version 20260809034052).
-- Recovered verbatim from supabase_migrations.schema_migrations on 2026-12-10;
-- the original file was lost with the repository.

-- Invoice types (implementation / monthly / standard)
do $$ begin
  create type invoice_kind as enum ('standard','implementation','monthly');
exception when duplicate_object then null; end $$;

alter table invoices
  add column if not exists invoice_type invoice_kind not null default 'standard';
alter table recurring_invoices
  add column if not exists invoice_type invoice_kind not null default 'monthly';

-- Short client code used to build systematic invoice numbers
alter table contacts add column if not exists code text;

-- Company "From" / remittance block (for the printed document)
alter table company_settings
  add column if not exists contact_name text,
  add column if not exists phone text,
  add column if not exists email text,
  add column if not exists website text,
  add column if not exists payment_instructions text,
  add column if not exists invoice_footer text;

-- Per (client, type) sequence counters -> HCFL-IMP-001, REGEN-MON-001, ...
create table if not exists invoice_seq_counters (
  client_code text not null,
  type_code   text not null,
  last_number int  not null default 0,
  primary key (client_code, type_code)
);
alter table invoice_seq_counters enable row level security;
do $$ begin
  create policy invoice_seq_counters_all on invoice_seq_counters
    for all to authenticated using (true) with check (true);
exception when duplicate_object then null; end $$;

-- Systematic invoice number: {CLIENT}-{TYPE}-{NNN}
create or replace function next_client_invoice_number(p_contact uuid, p_type invoice_kind)
returns text
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v_client text; v_type text; v_n int;
begin
  select upper(coalesce(nullif(c.code,''),
           regexp_replace(upper(left(c.name,5)),'[^A-Z0-9]','','g')))
    into v_client
    from contacts c where c.id = p_contact;
  v_client := coalesce(nullif(v_client,''), 'DOM');
  v_type := case p_type
              when 'implementation' then 'IMP'
              when 'monthly'        then 'MON'
              else 'INV' end;
  insert into invoice_seq_counters (client_code, type_code) values (v_client, v_type)
    on conflict (client_code, type_code) do nothing;
  update invoice_seq_counters set last_number = last_number + 1
    where client_code = v_client and type_code = v_type
    returning last_number into v_n;
  return v_client || '-' || v_type || '-' || lpad(v_n::text, 3, '0');
end;
$fn$;

-- Assign a systematic number at post time when the draft has none
create or replace function post_invoice(p_invoice uuid)
returns uuid
language plpgsql
set search_path to 'public'
as $fn$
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

  if coalesce(v_inv.number,'') = '' then
    v_inv.number := next_client_invoice_number(v_inv.contact_id, v_inv.invoice_type);
    update invoices set number = v_inv.number where id = p_invoice;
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
$fn$;

-- Seed client codes, existing invoice types, and the company From block
update contacts set code = 'HCFL'  where lower(name) = 'home crew'  and coalesce(code,'') = '';
update contacts set code = 'REGEN' where lower(name) = 'regen ortho' and coalesce(code,'') = '';

update invoices i set invoice_type = 'implementation'
  from contacts c where i.contact_id = c.id and lower(c.name) = 'home crew';
update invoices i set invoice_type = 'monthly'
  from contacts c where i.contact_id = c.id and lower(c.name) = 'regen ortho';

update company_settings set
  contact_name        = coalesce(contact_name, 'Nicholas Kashuba'),
  phone               = coalesce(phone, '561-727-4597'),
  email               = coalesce(email, 'Nicholasbkashuba@gmail.com'),
  payment_instructions = coalesce(payment_instructions, 'Payable by check.'),
  invoice_footer      = coalesce(invoice_footer, 'Thank you for your business.')
  where id = 1;
