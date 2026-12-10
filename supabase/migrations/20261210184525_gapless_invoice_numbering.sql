-- =====================================================================
-- One global, gapless invoice counter that issues plain sequential
-- numbers as text ("10018", "10019", ...), matching the numbers clients
-- actually receive. Replaces the per-year INV-YYYY-NNNN counter and the
-- per-client CLIENT-TYPE-NNN fallback used by post_invoice().
--
-- The old functions and tables (next_invoice_number(int),
-- next_client_invoice_number(uuid, invoice_kind), invoice_number_counters,
-- invoice_seq_counters) are left in place, unused. Grep the app before
-- dropping any of them.
-- =====================================================================

create table if not exists invoice_counter (
  id          int primary key default 1 check (id = 1),
  last_number int not null check (last_number >= 0),
  updated_at  timestamptz not null default now()
);
comment on table invoice_counter is
  'Single-row global invoice counter. next_global_invoice_number() locks this row, so numbers are issued in order and a rolled-back insert gives its number back.';

alter table invoice_counter enable row level security;
do $$ begin
  create policy invoice_counter_all on invoice_counter
    for all to authenticated using (true) with check (true);
exception when duplicate_object then null; end $$;

drop trigger if exists trg_invoice_counter_updated on invoice_counter;
create trigger trg_invoice_counter_updated before update on invoice_counter
  for each row execute function set_updated_at();

-- Seed from the data, not a constant: the highest purely numeric invoice
-- number already issued (10017 at the time of writing), so the next one
-- issued is max + 1. On a database with no numeric invoices yet the
-- counter starts at 10000, so the first invoice is 10001.
insert into invoice_counter (id, last_number)
select 1, coalesce(max(number::int), 10000)
  from invoices
 where number ~ '^[0-9]+$'
on conflict (id) do nothing;

-- Issue the next number. Runs inside the caller's transaction: the row
-- lock taken by UPDATE serializes concurrent inserts, and if the insert
-- rolls back the increment rolls back with it, so there are no gaps.
-- greatest(...) guards against a number that was typed in by hand above
-- the counter; invoices.number is unique, so this never duplicates.
create or replace function next_global_invoice_number()
returns text
language plpgsql
set search_path to 'public'
as $function$
declare v_n int;
begin
  update invoice_counter
     set last_number = greatest(
           last_number,
           (select coalesce(max(number::int), 0) from invoices where number ~ '^[0-9]+$')
         ) + 1
   where id = 1
   returning last_number into v_n;

  if v_n is null then
    raise exception 'invoice_counter row is missing; run the gapless_invoice_numbering migration';
  end if;

  return v_n::text;
end;
$function$;

comment on function next_global_invoice_number() is
  'Global gapless invoice number as text, e.g. "10018". Call only inside the transaction that inserts the invoice.';

-- Drafts get their number at insert time (same trigger as before, new source).
create or replace function invoices_assign_number()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  if new.number is null or btrim(new.number) = '' then
    new.number := next_global_invoice_number();
  end if;
  return new;
end;
$function$;

drop trigger if exists trg_invoices_assign_number on invoices;
create trigger trg_invoices_assign_number
  before insert on invoices
  for each row execute function invoices_assign_number();

-- post_invoice(): identical to the live version except that an unnumbered
-- invoice now gets next_global_invoice_number() instead of next_client_invoice_number().
create or replace function post_invoice(p_invoice uuid)
returns uuid
language plpgsql
set search_path to 'public'
as $function$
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

  if coalesce(btrim(v_inv.number), '') = '' then
    v_inv.number := next_global_invoice_number();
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
$function$;
