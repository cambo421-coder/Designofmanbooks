-- =====================================================================
-- Customer payments against an invoice, done in one transaction:
--   Dr deposit account / Cr the invoice's AR account,
--   payments_received row, invoices.amount_paid and status (partial/paid).
--
-- The September $2,000 payment was recorded with no invoice as
-- Dr 1010 / Cr 4010, which double-counts income once the invoice is
-- posted. The "Record income / payment" flow should call this function
-- whenever an invoice is selected, and only post straight to an income
-- account for payments that genuinely have no invoice.
-- =====================================================================

create or replace function record_invoice_payment(
  p_invoice         uuid,
  p_amount          numeric,
  p_payment_date    date            default current_date,
  p_deposit_account uuid            default null,
  p_method          payment_method  default 'bank_transfer',
  p_reference       text            default null,
  p_memo            text            default null
)
returns uuid
language plpgsql
set search_path to 'public'
as $function$
declare
  v_inv     record;
  v_deposit uuid;
  v_ar      uuid;
  v_je      uuid;
  v_payment uuid;
  v_paid    numeric;
  v_memo    text;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'Payment amount must be greater than zero';
  end if;

  -- Lock the invoice row so two payments cannot both read the old amount_paid.
  select * into v_inv from invoices where id = p_invoice for update;
  if v_inv.id is null then
    raise exception 'Invoice % not found', p_invoice;
  end if;
  if v_inv.status = 'void' then
    raise exception 'Cannot record a payment against void invoice %', v_inv.number;
  end if;
  if v_inv.status = 'draft' or v_inv.journal_entry_id is null then
    raise exception 'Invoice % is not posted yet; post it before recording a payment', v_inv.number;
  end if;
  if v_inv.amount_paid + p_amount > v_inv.total then
    raise exception 'Payment of % would overpay invoice % (total %, already paid %)',
      p_amount, v_inv.number, v_inv.total, v_inv.amount_paid;
  end if;

  v_deposit := coalesce(p_deposit_account, (select id from accounts where code = '1010'));
  if v_deposit is null then
    raise exception 'No deposit account given and no account 1010 found';
  end if;
  v_ar := coalesce(v_inv.ar_account_id, (select id from accounts where code = '1200'));

  v_memo := coalesce(p_memo, 'Payment on invoice ' || v_inv.number);

  v_je := create_journal_entry(
    p_payment_date, v_memo,
    jsonb_build_array(
      jsonb_build_object('account_id', v_deposit, 'debit', p_amount, 'credit', 0, 'memo', v_memo),
      jsonb_build_object('account_id', v_ar,      'debit', 0, 'credit', p_amount, 'memo', v_memo)),
    'payment_received', null, p_reference);

  insert into payments_received (
    contact_id, invoice_id, payment_date, amount, method, reference, memo,
    deposit_account_id, income_account_id, journal_entry_id)
  values (
    v_inv.contact_id, p_invoice, p_payment_date, p_amount, p_method, p_reference, p_memo,
    v_deposit, null, v_je)
  returning id into v_payment;

  -- Point the entry back at the payment row.
  update journal_entries set source_id = v_payment where id = v_je;

  v_paid := v_inv.amount_paid + p_amount;
  update invoices
     set amount_paid = v_paid,
         status = (case when v_paid >= total then 'paid' else 'partial' end)::invoice_status
   where id = p_invoice;

  return v_payment;
end;
$function$;

comment on function record_invoice_payment(uuid, numeric, date, uuid, payment_method, text, text) is
  'Record a customer payment against a posted invoice: Dr deposit account / Cr AR, payments_received row, and amount_paid + status on the invoice. Returns the payments_received id.';

-- Keep amount_paid honest if a payment row that points at an invoice is deleted.
create or replace function payments_received_unapply()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
declare v_total numeric; v_paid numeric;
begin
  if old.invoice_id is not null then
    select total into v_total from invoices where id = old.invoice_id for update;
    select coalesce(sum(amount), 0) into v_paid
      from payments_received where invoice_id = old.invoice_id and id <> old.id;
    update invoices
       set amount_paid = v_paid,
           status = case when status in ('void','draft') then status
                         when v_paid <= 0 then 'open'::invoice_status
                         when v_paid >= v_total then 'paid'::invoice_status
                         else 'partial'::invoice_status end
     where id = old.invoice_id;
    if old.journal_entry_id is not null then
      delete from journal_entries where id = old.journal_entry_id;
    end if;
  end if;
  return old;
end;
$function$;

drop trigger if exists trg_payments_received_unapply on payments_received;
create trigger trg_payments_received_unapply
  after delete on payments_received
  for each row execute function payments_received_unapply();
