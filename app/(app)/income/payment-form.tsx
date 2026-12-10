"use client";

import { useState } from "react";
import { Field, Input, Select } from "@/components/ui";
import { SubmitButton } from "@/components/submit-button";
import { money, titleize } from "@/lib/format";

type Option = { id: string; code?: string | null; name: string };
export type OpenInvoiceOption = {
  id: string;
  number: string;
  contact_id: string | null;
  contact_name: string;
  balance: number;
};

const METHODS = ["bank_transfer", "ach", "check", "card", "cash", "wire", "paypal", "stripe", "other"];

// "Record payment" form. A customer payment normally pays an invoice, so the
// invoice picker comes first and drives the rest: with an invoice chosen the
// money is applied to A/R by the database (record_invoice_payment); without one,
// and only after an explicit confirmation when the customer has open invoices,
// it posts straight to an income account. The server action enforces the same
// rule; this component only keeps the form honest.
export function PaymentForm({
  action,
  banks,
  customers,
  openInvoices,
  incomeAccounts,
  today,
}: {
  action: (formData: FormData) => Promise<void>;
  banks: Option[];
  customers: Option[];
  openInvoices: OpenInvoiceOption[];
  incomeAccounts: Option[];
  today: string;
}) {
  const [customerId, setCustomerId] = useState("");
  const [invoiceId, setInvoiceId] = useState("");

  const invoicesShown = customerId
    ? openInvoices.filter((i) => i.contact_id === customerId)
    : openInvoices;
  const customerHasOpen = !!customerId && invoicesShown.length > 0;
  const needsConfirmation = !invoiceId && customerHasOpen;

  function pickInvoice(id: string) {
    setInvoiceId(id);
    const inv = openInvoices.find((i) => i.id === id);
    if (inv?.contact_id) setCustomerId(inv.contact_id);
  }

  function pickCustomer(id: string) {
    setCustomerId(id);
    const inv = openInvoices.find((i) => i.id === invoiceId);
    if (inv && inv.contact_id !== id) setInvoiceId("");
  }

  return (
    <form action={action} className="grid sm:grid-cols-3 gap-4">
      <Field label="Customer">
        <Select name="contact_id" value={customerId} onChange={(e) => pickCustomer(e.target.value)}>
          <option value="">— None —</option>
          {customers.map((c) => (<option key={c.id} value={c.id}>{c.name}</option>))}
        </Select>
      </Field>
      <Field
        label="Invoice"
        className="sm:col-span-2"
        hint={
          invoicesShown.length === 0
            ? customerId
              ? "This customer has no open invoices."
              : "No open invoices."
            : "Pick the invoice this payment pays."
        }
      >
        <Select name="invoice_id" value={invoiceId} onChange={(e) => pickInvoice(e.target.value)}>
          <option value="">No invoice</option>
          {invoicesShown.map((i) => (
            <option key={i.id} value={i.id}>
              #{i.number} · {i.contact_name} · {money(i.balance)} open
            </option>
          ))}
        </Select>
      </Field>

      <Field label="Date"><Input name="payment_date" type="date" defaultValue={today} required /></Field>
      <Field label="Amount"><Input name="amount" type="number" step="0.01" min="0" required /></Field>
      <Field label="Deposit to (bank)">
        <Select name="deposit_account_id" required defaultValue="">
          <option value="" disabled>Select…</option>
          {banks.map((a) => (<option key={a.id} value={a.id}>{a.code} · {a.name}</option>))}
        </Select>
      </Field>

      {!invoiceId && (
        <Field label="Income account" hint="Only for a payment that has no invoice.">
          <Select name="income_account_id" defaultValue="">
            <option value="">— None —</option>
            {incomeAccounts.map((a) => (<option key={a.id} value={a.id}>{a.code} · {a.name}</option>))}
          </Select>
        </Field>
      )}
      <Field label="Method">
        <Select name="method" defaultValue="bank_transfer">
          {METHODS.map((m) => (<option key={m} value={m}>{titleize(m)}</option>))}
        </Select>
      </Field>
      <Field label="Reference"><Input name="reference" placeholder="Check / txn #" /></Field>
      <Field label="Memo" className={invoiceId ? "sm:col-span-2" : ""}><Input name="memo" /></Field>

      {needsConfirmation && (
        <div className="sm:col-span-3 rounded-md bg-warning/10 border border-warning/30 px-3 py-2 text-sm text-warning">
          <p>
            This customer has {invoicesShown.length === 1 ? "an open invoice" : `${invoicesShown.length} open invoices`}.
            Payments should be applied to an invoice so A/R and income stay right.
          </p>
          <label className="mt-2 inline-flex items-center gap-2 text-foreground">
            <input type="checkbox" name="confirm_no_invoice" />
            Record without an invoice and post straight to income
          </label>
        </div>
      )}

      <div className="sm:col-span-3"><SubmitButton>Record payment</SubmitButton></div>
    </form>
  );
}
