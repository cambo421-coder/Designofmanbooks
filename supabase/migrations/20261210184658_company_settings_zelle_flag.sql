-- =====================================================================
-- Payment options shown on the invoice document / email.
-- Zelle is not receiving payments right now (Nick, mid-November 2026),
-- so any "Zelle to designofman" line must be behind a switch, off for now.
-- The wording of the payment options themselves is NOT changed here;
-- Cameron decides that.
-- =====================================================================

alter table company_settings
  add column if not exists accept_zelle boolean not null default false,
  add column if not exists zelle_handle text;

comment on column company_settings.accept_zelle is
  'When true the invoice PDF and email list Zelle as a payment option. Off since 2026-11: Zelle is not receiving payments.';
comment on column company_settings.zelle_handle is
  'The Zelle name/handle to print when accept_zelle is on, e.g. "designofman".';

update company_settings
   set accept_zelle = false,
       zelle_handle = coalesce(zelle_handle, 'designofman')
 where id = 1;
