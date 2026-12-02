import Link from "next/link"
import { redirect } from "next/navigation"
import { z } from "zod"
import { createClient } from "@/lib/supabase/server"
import { requireUser } from "@/lib/supabase/require-user"
import { changePlatformSettings, testBrokerConnection } from "./actions"
import OrganizationStatusForm from "./organization-status-form"

export const dynamic = "force-dynamic"

const notices: Record<string, string> = {
  saved: "Change saved.",
  invalid: "Enter a valid user UUID or broker.",
  failed: "Change failed. Check that the user exists, is in the required state, and is not an active platform admin being revoked. You cannot remove your own admin role.",
  "organization-failed": "Organization status could not be changed. It may have changed already or no longer exist.",
  "emqx-check-ok": "EMQX prerequisites check passed: webhook secret is configured and the restricted database lookup is reachable. EMQX itself was not tested.",
  "emqx-check-failed": "EMQX prerequisites check failed. Check the webhook secret and restricted database connection in Coolify, then check server logs.",
  "mosquitto-check-ok": "Mosquitto Dynamic Security responded and required default ACLs deny access. Other broker settings were not verified.",
  "mosquitto-check-failed": "Mosquitto readiness check failed. Check its Coolify connection settings, TLS, Dynamic Security and deny defaults.",
}

export default async function Platform({ searchParams }: { searchParams: Promise<{ message?: string; after?: string }> }) {
  const params = await searchParams
  const cursor = z.string().uuid().optional().safeParse(params.after)
  if (!cursor.success) redirect("/platform?message=invalid")
  const supabase = await createClient()
  const user = await requireUser(supabase)
  const admin = await supabase.rpc("aitronics_org_is_platform_admin")
  if (admin.error) throw new Error(`Unable to verify platform administration: ${admin.error.message}`)
  if (!admin.data) redirect("/")

  const [approvals, admins, settings, audit, organizations] = await Promise.all([
    supabase.from("aitronics_org_approved_users").select("user_id, deleted_at").order("created_at", { ascending: false }).limit(100),
    supabase.from("aitronics_org_platform_admins").select("user_id, deleted_at").is("deleted_at", null).limit(100),
    supabase.from("aitronics_org_platform_settings").select("emqx_enabled, mosquitto_enabled").single(),
    supabase.from("aitronics_org_platform_audit").select("id, actor_user_id, action, target_user_id, details, created_at").order("created_at", { ascending: false }).limit(50),
    supabase.rpc("aitronics_org_list_platform_organizations", { after_id: cursor.data ?? null }),
  ])
  for (const result of [approvals, admins, settings, audit, organizations]) {
    if (result.error) throw new Error(`Unable to load platform administration: ${result.error.message}`)
  }
  if (!settings.data) throw new Error("Platform settings are missing")
  const adminIds = new Set((admins.data ?? []).map((entry) => entry.user_id))
  const notice = params.message
  const orgs: { id: string; name: string; broker_provider: string; platform_suspended_at: string | null }[] = organizations.data ?? []
  const emqxConfigured = Boolean(process.env.MQTT_DATABASE_URL && (process.env.EMQX_WEBHOOK_SECRET?.length ?? 0) >= 32)
  const mosquittoConfigured = Boolean(process.env.MOSQUITTO_ADMIN_URL && process.env.MOSQUITTO_ADMIN_USERNAME && process.env.MOSQUITTO_ADMIN_PASSWORD)

  return <main className="mx-auto max-w-5xl space-y-6 p-6">
    <header><Link href="/" className="text-sm text-cyan-400">← Devices</Link><h1 className="mt-4 text-3xl font-semibold">Platform administration</h1><p className="mt-2 text-sm text-slate-400">Manage platform access and broker availability. Organization data remains membership-restricted.</p></header>
    {notice && notices[notice] && <p role="status" className="rounded-lg border border-slate-700 p-3 text-sm">{notices[notice]}</p>}
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Manage user access</h2><p className="text-sm text-slate-400">Enter an existing Supabase Auth user UUID. Accounts must be provisioned in Supabase first.</p><form action={changePlatformSettings} className="flex flex-wrap gap-2"><label className="sr-only" htmlFor="approval-user">User UUID</label><input id="approval-user" className="field max-w-md" name="target" placeholder="User UUID" required /><button className="button" name="action" value="approve">Approve user</button><button className="button" name="action" value="revoke">Revoke access</button></form></section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Platform administrators</h2><p className="text-sm text-slate-400">Grant this role only to an approved user. You cannot remove your own role.</p><form action={changePlatformSettings} className="flex flex-wrap gap-2"><label className="sr-only" htmlFor="admin-user">Approved user UUID</label><input id="admin-user" className="field max-w-md" name="target" placeholder="Approved user UUID" required /><button className="button" name="action" value="grant-admin">Grant role</button><button className="button" name="action" value="remove-admin">Remove role</button></form><p className="text-xs text-slate-400">Active admins (up to 100): {(admins.data ?? []).map((entry) => entry.user_id).join(", ") || "none"}</p></section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Broker availability</h2><p className="text-sm text-slate-400">Disabling blocks new selections and credentials. Existing connections and credentials are not revoked.</p>{(["emqx", "mosquitto"] as const).map((provider) => {
      const enabled = provider === "emqx" ? settings.data.emqx_enabled : settings.data.mosquitto_enabled
      return <form action={changePlatformSettings} key={provider} className="flex items-center justify-between gap-3"><input type="hidden" name="target" value={provider} /><span className="text-sm">{provider === "emqx" ? "EMQX" : "Mosquitto"}: {enabled ? "enabled" : "disabled"}</span><button className="button" name="action" value={enabled ? "disable-broker" : "enable-broker"}>{enabled ? "Disable" : "Enable"}</button></form>
    })}</section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Broker connection checks</h2><p className="text-sm text-slate-400">Endpoints and secrets are configured in Coolify. EMQX requires separate broker-side callback configuration; the EMQX check only tests the app prerequisites. Mosquitto checks Dynamic Security and its default ACLs, not all broker security settings.</p><p className="text-sm text-slate-400">EMQX prerequisites: {emqxConfigured ? "configuration supplied" : "configuration missing or invalid"} · Mosquitto: {mosquittoConfigured ? "configuration supplied" : "configuration missing"}. These indicators do not verify connectivity.</p><div className="flex flex-wrap gap-2">{(["emqx", "mosquitto"] as const).map((provider) => <form action={testBrokerConnection} key={provider}><input type="hidden" name="provider" value={provider} /><button className="button">Check {provider === "emqx" ? "EMQX prerequisites" : "Mosquitto"}</button></form>)}</div></section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Organizations</h2><p className="text-sm text-slate-400">Suspension blocks organization app access and new credentials. Existing broker credentials and sessions continue; revoke them separately. Showing up to 100 organizations.</p><ul className="space-y-3">{orgs.map((org) => <li key={org.id} className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-800 pt-3"><span className="break-all text-sm">{org.name} · {org.id} · {org.broker_provider} · {org.platform_suspended_at ? "suspended" : "active"}</span><OrganizationStatusForm id={org.id} name={org.name} suspended={org.platform_suspended_at !== null} /></li>)}</ul><div className="flex gap-4 text-sm text-cyan-400">{cursor.data && <Link href="/platform">First page</Link>}{orgs.length === 100 && <Link href={`/platform?after=${encodeURIComponent(orgs[orgs.length - 1].id)}`}>Next page</Link>}</div></section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">User access</h2><p className="text-sm text-slate-400">Showing the 100 most recently created approval records. To revoke an administrator, remove their platform role first.</p><ul className="space-y-3">{(approvals.data ?? []).map((entry) => <li key={entry.user_id} className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-800 pt-3"><span className="break-all text-sm">{entry.user_id} · {entry.deleted_at ? "revoked" : "approved"}{adminIds.has(entry.user_id) ? " · platform admin" : ""}</span>{!entry.deleted_at && entry.user_id !== user.id && <form action={changePlatformSettings}><input type="hidden" name="target" value={entry.user_id} /><button className="button" name="action" value="revoke">Revoke access</button></form>}</li>)}</ul></section>
    <section className="panel p-5 space-y-3"><h2 className="font-semibold">Recent platform changes</h2><p className="text-sm text-slate-400">Last 50 changes made through platform administration; bootstrap and direct database changes are not recorded.</p><ul className="space-y-3">{(audit.data ?? []).map((entry) => <li key={entry.id} className="break-all border-t border-slate-800 pt-3 text-xs text-slate-400">{entry.created_at} · {entry.action} · Actor: {entry.actor_user_id} {entry.target_user_id && `· User: ${entry.target_user_id}`} · {JSON.stringify(entry.details)}</li>)}</ul></section>
  </main>
}
