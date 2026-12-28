import { Field, Input } from "@/components/ui";
import { SubmitButton } from "@/components/submit-button";
import { AuthShell } from "@/components/auth-shell";
import { createClient } from "@/lib/supabase/server";
import { updatePassword } from "./actions";

export const dynamic = "force-dynamic";

// Reached from the email link via /auth/callback, which signs the user in.
// Middleware sends anyone without a session back to /login.
export default async function ResetPasswordPage({
  searchParams,
}: {
  searchParams: Promise<{ error?: string }>;
}) {
  const { error } = await searchParams;
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  return (
    <AuthShell
      title="Choose a new password"
      description={user?.email ? `For ${user.email}` : undefined}
      error={error}
    >
      <form action={updatePassword} className="space-y-4">
        <Field label="New password" hint="At least 8 characters.">
          <Input name="password" type="password" required minLength={8} autoComplete="new-password" />
        </Field>
        <Field label="Confirm new password">
          <Input name="confirm" type="password" required minLength={8} autoComplete="new-password" />
        </Field>
        <SubmitButton className="w-full">Update password</SubmitButton>
      </form>
    </AuthShell>
  );
}
