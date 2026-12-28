import Link from "next/link";
import { Field, Input } from "@/components/ui";
import { SubmitButton } from "@/components/submit-button";
import { AuthShell } from "@/components/auth-shell";
import { requestReset } from "./actions";

export default async function ForgotPasswordPage({
  searchParams,
}: {
  searchParams: Promise<{ error?: string; message?: string }>;
}) {
  const { error, message } = await searchParams;
  return (
    <AuthShell
      title="Reset your password"
      description="Enter your login email and we'll send you a link to set a new password."
      error={error}
      message={message}
    >
      <form action={requestReset} className="space-y-4">
        <Field label="Email">
          <Input name="email" type="email" required autoComplete="email" />
        </Field>
        <SubmitButton className="w-full">Send reset link</SubmitButton>
      </form>
      <div className="text-center">
        <Link href="/login" className="text-xs text-muted-foreground hover:text-foreground">
          Back to sign in
        </Link>
      </div>
    </AuthShell>
  );
}
