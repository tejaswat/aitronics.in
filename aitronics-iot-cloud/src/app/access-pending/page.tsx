import { signOut } from "../actions"

export const dynamic = "force-dynamic"

export default function AccessPending() {
  return (
    <main className="flex min-h-screen items-center justify-center px-5">
      <div className="panel w-full max-w-md p-7">
        <h1 className="text-xl font-semibold">Access not approved</h1>
        <p className="mt-3 text-sm text-slate-400">
          Your Supabase account must be approved by an AItronics administrator before you can access this application.
        </p>
        <form action={signOut} className="mt-6"><button className="button">Sign out</button></form>
      </div>
    </main>
  )
}
