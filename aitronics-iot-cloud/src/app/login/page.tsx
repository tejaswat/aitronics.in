import { Radio } from "lucide-react"
import { signIn } from "../actions"

export const dynamic = "force-dynamic"

export default async function Login({ searchParams }: { searchParams: Promise<{ error?: string }> }) {
  const { error } = await searchParams
  return (
    <main className="flex min-h-screen items-center justify-center px-5">
      <div className="w-full max-w-sm">
        <div className="mb-8 flex items-center gap-3">
          <div className="rounded-xl bg-cyan-400 p-2 text-slate-950"><Radio size={22} /></div>
          <div><p className="font-semibold">AItronics</p><p className="text-xs text-slate-400">IoT Cloud</p></div>
        </div>
        <div className="panel p-7">
          <h1 className="text-2xl font-semibold">Welcome back</h1>
          <p className="mt-2 text-sm text-slate-400">Sign in to your device workspace.</p>
          {error && <p role="alert" className="mt-5 rounded-lg border border-red-900 bg-red-950/50 p-3 text-sm text-red-200">
            {error === "invalid" ? "Enter a valid email and password." : "Unable to sign in. Check your credentials and try again."}
          </p>}
          <form action={signIn} className="mt-6 space-y-4">
            <div><label className="label" htmlFor="email">Email</label><input className="field" id="email" name="email" type="email" autoComplete="email" required /></div>
            <div><label className="label" htmlFor="password">Password</label><input className="field" id="password" name="password" type="password" autoComplete="current-password" required /></div>
            <button className="button w-full" type="submit">Sign in</button>
          </form>
        </div>
      </div>
    </main>
  )
}
