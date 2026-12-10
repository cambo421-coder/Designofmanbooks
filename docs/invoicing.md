# Invoicing

How invoices, recurring templates and customer payments work in Books, and the
state of the live data. Keep this current: it is the document the owners check
before touching the ledger.

## Numbering

Invoices use one global, gapless counter (`invoice_counter`, read through
`next_global_invoice_number()`), issued as a plain integer in text form: 10001,
10002, … The number is assigned when the draft row is inserted
(`invoices_assign_number()`), or by `post_invoice()` if the draft somehow has
none. The counter is taken inside the insert's transaction, so a rollback
returns the number. The old `INV-YYYY-NNNN` and `CLIENT-TYPE-NNN` functions
(`next_invoice_number`, `next_client_invoice_number`) and their counter tables
(`invoice_number_counters`, `invoice_seq_counters`) remain in the schema but
nothing calls them; they can be dropped in a later migration.

The app prints `invoices.number` exactly as stored: on the invoice document, in
the acceptance page footer, in the email subject (`Invoice 10018 from Design of
Man`) and in the lists. Because the number is text, lists sort by `issue_date`
or `created_at`, never by `number`.

A number can still be typed in by hand on the Create invoice form. The counter
guards against that with `greatest(counter, max existing number)`, so a typed
10030 would make the next automatic number 10031.

## Recurring templates

`recurring_invoices` holds one template per retainer client. Eight are active,
all monthly, billed in advance, issued on the 1st and due on the 20th
(`net_days` 19), income account 4010 Web Development Income, tax treatment
`nontaxable_service`, `start_date` = `next_run_date` = 2027-01-01:

| Client | Amount | Line description |
| --- | ---: | --- |
| RegenOrtho | 1,000.00 | `{Month YYYY} retainer` |
| Abacoa | 750.00 | `{Month YYYY} retainer` |
| Elite | 750.00 | `{Month YYYY} retainer` |
| Legacy | 750.00 | `{Month YYYY} retainer` |
| Legends Radio | 750.00 | `{Month YYYY}: site, social media, listener newsletter` |
| Preferred Life Care | 500.00 | `{Month YYYY} retainer` |
| IV League | 500.00 | `{Month YYYY} retainer` |
| Real Solutions | 500.00 | `{Month YYYY} retainer` |

`generate_due_recurring_invoices(p_through, p_recurring_id)` creates one draft
per template whose `next_run_date` is on or before `p_through`, fills
`{Month YYYY}` from the service period ("January 2027 retainer"), writes one
line to the template's income account, and advances `next_run_date`. It checks
for an existing invoice for the same template and period before inserting, so
re-running it never consumes a number. The first production run is
2027-01-01 and will produce drafts 10018 to 10025 for January 2027. Drafts are
reviewed on the Recurring Invoices page and posted with "Finalize & post".

The templates that were active before December 2026 are kept, deactivated.

## Payments

A customer payment pays an invoice. On the Income page the Record payment form
asks for the invoice first; when one is chosen the server action calls
`record_invoice_payment()`, which in one transaction posts Dr deposit account /
Cr the invoice's A/R account (1200 by default), inserts the `payments_received`
row, and sets `amount_paid` and `status` (`partial` or `paid`). It refuses
drafts, void invoices and overpayments.

A payment with no invoice posts Dr deposit / Cr the chosen income account. If
the customer has open invoices the form shows a warning and the payment is
refused until "Record without an invoice" is ticked. Use that only for money
that genuinely has no invoice behind it.

Deleting a payment that was applied to an invoice reverses it: the trigger
`trg_payments_received_unapply` removes the journal entry and recomputes
`amount_paid` and `status`.

## Payment options on the invoice

The Payment block prints `company_settings.payment_instructions` (today
"Payable by check.") and "Make checks payable to …". Zelle is behind
`company_settings.accept_zelle`, off for now; when it is turned on in Settings
the invoice and the email also list "Zelle to {zelle_handle}". Do not change the
wording of the payment options without asking Cameron.

## Outstanding items

- **#10003.** A known gap in the Chase sequence, still being confirmed with
  Cameron. Do not add it.
- **Placeholder recurring expenses** (Claude $300, Supabase $25, Vercel $40,
  Hosting $60) are templates only. Do not post anything for them until the real
  amounts are confirmed.
- **Semrush** stays on 2050 (credit card) as recorded.
- **Payment dates marked "date unconfirmed"** stay as they are until confirmed.
- **Legacy numbering objects** are unused and can be dropped once nothing
  references them.

## 2026-12-10 cleanup

The live database was reconciled to the Chase invoices by hand: #10001, #10002
and #10004–#10017 were entered and posted with balanced entries (#10003 is a
known gap, still being confirmed with Cameron); payments were recorded through
November and the eight December invoices (#10010–#10017, $5,500) are open;
`REGEN-INV-001` was voided with a reversing entry; the September 15 $2,000
payment was linked to #10002 and reclassed from 4010 to A/R; contacts were
added for the current clients and the Google Workspace and Semrush vendors;
five expenses were posted to 6010 from 2050; and every old recurring template
was deactivated. End state: trial balance $28,021.52 both sides, A/R $5,500,
checking $8,350, 4010 revenue $13,850. New 2027 templates were added on
2026-12-10 and first run on 2027-01-01.

The same day four migrations went live (`20261210184525` to `20261210184658`):
gapless numbering, the 2027 templates, `record_invoice_payment()` and the Zelle
setting. They were tested on a local PostgreSQL copy of production first; the
checks are recorded in the pull request that added them.

## Last verified

2026-12-10. Trial balance 28,021.52 = 28,021.52; A/R (1200) 5,500.00 = open
invoice balances 5,500.00; checking (1010) 8,350.00; 4010 13,850.00; 17
invoices, highest number 10017; `invoice_counter.last_number` 10017; next
number 10018.
