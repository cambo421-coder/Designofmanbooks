"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { postEntry, cents } from "@/lib/ledger";
import { num, str } from "@/lib/format";
import type { Enums } from "@/types/database";

export async function createCustomer(formData: FormData) {
  const supabase = await createClient();
  const name = str(formData.get("name"));
  if (!name) redirect("/income?error=" + encodeURIComponent("Customer name is required."));
  const { error } = await supabase.from("contacts").insert({
    name: name!,
    type: "customer",
    email: str(formData.get("email")),
    is_1099: false,
  });
  if (error) redirect("/income?error=" + encodeURIComponent(error.message));
  revalidatePath("/income");
  redirect("/income");
}

async function arAccountId(supabase: Awaited<ReturnType<typeof createClient>>) {
  const { data } = await supabase
    .from("accounts")
    .select("id")
    .eq("subtype", "accounts_receivable")
    .order("code")
    .limit(1)
    .maybeSingle();
  return data?.id ?? null;
}

export async function createInvoice(formData: FormData) {
  const supabase = await createClient();
  const contact_id = str(formData.get("contact_id"));
  const income_account_id = str(formData.get("income_account_id"));
  const amount = cents(num(formData.get("amount")));
  const issue_date = str(formData.get("issue_date")) ?? new Date().toISOString().slice(0, 10);
  const description = str(formData.get("description"));
  const invoice_type =
    (str(formData.get("invoice_type")) ?? "standard") as Enums<"invoice_kind">;

  if (!contact_id || !income_account_id || !amount || amount <= 0) {
    redirect("/income?error=" + encodeURIComponent("Customer, income account and amount are required."));
  }
  const ar = await arAccountId(supabase);
  if (!ar) redirect("/income?error=" + encodeURIComponent("No Accounts Receivable account found."));

  // The number comes from the one global counter (10001, 10002, …) when the
  // row is inserted, unless one was typed in. See docs/invoicing.md.
  const typedNumber = str(formData.get("number"));

  const { data: invoice, error } = await supabase
    .from("invoices")
    .insert({
      contact_id,
      number: typedNumber,
      invoice_type,
      issue_date,
      due_date: str(formData.get("due_date")),
      status: "open",
      memo: description,
      subtotal: amount,
      total: amount,
      ar_account_id: ar,
    })
    .select("id, number")
    .single();
  if (error || !invoice) redirect("/income?error=" + encodeURIComponent(error?.message ?? "Failed."));

  await supabase.from("invoice_lines").insert({
    invoice_id: invoice.id,
    description,
    quantity: 1,
    unit_price: amount,
    amount,
    income_account_id,
  });

  try {
    const je = await postEntry(supabase, {
      date: issue_date,
      memo: description || "Invoice",
      lines: [
        { account_id: ar, debit: amount },
        { account_id: income_account_id, credit: amount },
      ],
      source: "invoice",
      sourceId: invoice.id,
      reference: invoice.number,
    });
    await supabase.from("invoices").update({ journal_entry_id: je }).eq("id", invoice.id);
  } catch (e) {
    await supabase.from("invoices").delete().eq("id", invoice.id);
    redirect("/income?error=" + encodeURIComponent((e as Error).message));
  }
  revalidatePath("/income");
  revalidatePath("/");
  redirect("/income");
}

export async function recordPayment(formData: FormData) {
  const supabase = await createClient();
  const contact_id = str(formData.get("contact_id"));
  const invoice_id = str(formData.get("invoice_id"));
  const amount = cents(num(formData.get("amount")));
  const payment_date = str(formData.get("payment_date")) ?? new Date().toISOString().slice(0, 10);
  const deposit_account_id = str(formData.get("deposit_account_id"));
  const method = (str(formData.get("method")) ?? "bank_transfer") as Enums<"payment_method">;
  const reference = str(formData.get("reference"));
  const memo = str(formData.get("memo"));
  const confirmNoInvoice = formData.get("confirm_no_invoice") === "on";
  const fail = (m: string) => redirect("/income?error=" + encodeURIComponent(m));

  if (!amount || amount <= 0) fail("Amount must be greater than zero.");
  if (!deposit_account_id) fail("Pick the account the money was deposited to.");

  if (invoice_id) {
    // Dr deposit account / Cr A/R; amount_paid and status are updated in the
    // same database transaction. Refuses drafts, void invoices and overpayments.
    const { error } = await supabase.rpc("record_invoice_payment", {
      p_invoice: invoice_id,
      p_amount: amount,
      p_payment_date: payment_date,
      p_deposit_account: deposit_account_id!,
      p_method: method,
      p_reference: reference ?? undefined,
      p_memo: memo ?? undefined,
    });
    if (error) fail(error.message);
  } else {
    // A customer payment should pay an invoice. Only go straight to income when
    // the customer has nothing open, or the user has said so explicitly.
    if (contact_id) {
      const { count } = await supabase
        .from("invoices")
        .select("id", { count: "exact", head: true })
        .eq("contact_id", contact_id)
        .in("status", ["open", "partial"]);
      if ((count ?? 0) > 0 && !confirmNoInvoice) {
        fail(
          "This customer has open invoices. Pick the invoice this payment pays, or tick \"Record without an invoice\" to post it straight to income."
        );
      }
    }
    const income_account_id = str(formData.get("income_account_id"));
    if (!income_account_id) fail("Pick an income account for a payment with no invoice.");

    const { data: payment, error } = await supabase
      .from("payments_received")
      .insert({
        contact_id,
        invoice_id: null,
        payment_date,
        amount,
        method,
        reference,
        memo,
        deposit_account_id: deposit_account_id!,
        income_account_id,
      })
      .select("id")
      .single();
    if (error || !payment) fail(error?.message ?? "Failed.");

    try {
      const je = await postEntry(supabase, {
        date: payment_date,
        memo: memo ?? "Payment received",
        lines: [
          { account_id: deposit_account_id!, debit: amount },
          { account_id: income_account_id!, credit: amount },
        ],
        source: "payment_received",
        sourceId: payment!.id,
        reference,
      });
      await supabase.from("payments_received").update({ journal_entry_id: je }).eq("id", payment!.id);
    } catch (e) {
      await supabase.from("payments_received").delete().eq("id", payment!.id);
      fail((e as Error).message);
    }
  }

  revalidatePath("/income");
  revalidatePath("/");
  redirect("/income");
}

export async function deletePayment(formData: FormData) {
  const supabase = await createClient();
  const id = str(formData.get("id"));
  if (!id) redirect("/income");
  const { data: p } = await supabase
    .from("payments_received")
    .select("journal_entry_id, invoice_id")
    .eq("id", id)
    .maybeSingle();
  // A payment applied to an invoice is unwound by the database (trigger
  // trg_payments_received_unapply): entry reversed, amount_paid and status
  // recomputed. A direct-to-income payment has no trigger, so drop its entry here.
  if (p?.journal_entry_id && !p.invoice_id) {
    await supabase.from("journal_entries").delete().eq("id", p.journal_entry_id);
  }
  const { error } = await supabase.from("payments_received").delete().eq("id", id);
  if (error) redirect("/income?error=" + encodeURIComponent(error.message));
  revalidatePath("/income");
  revalidatePath("/");
  redirect("/income");
}

export async function deleteInvoice(formData: FormData) {
  const supabase = await createClient();
  const id = str(formData.get("id"));
  if (!id) redirect("/income");
  const { data: inv } = await supabase.from("invoices").select("journal_entry_id").eq("id", id).maybeSingle();
  if (inv?.journal_entry_id) await supabase.from("journal_entries").delete().eq("id", inv.journal_entry_id);
  await supabase.from("invoices").delete().eq("id", id);
  revalidatePath("/income");
  redirect("/income");
}
