import { Boxes, Building2, LogOut, Radio, ShieldCheck } from "lucide-react"
import Link from "next/link"
import { createClient } from "@/lib/supabase/server"
import { requireUser } from "@/lib/supabase/require-user"
import { createDevice, createOrganization, renameDevice, selectBroker, signOut } from "./actions"
import IssueCredential from "./issue-credential"

export const dynamic = "force-dynamic"

type Organization = { id: string; name: string; broker_provider: "emqx" | "mosquitto" }
type Device = { id: string; name: string; serial_number: string; status: string; created_at: string }
type AuditEntry = {
  id: string
  actor_user_id: string | null
  entity_type: string
  entity_id: string
  action: string
  old_data: Record<string, unknown> | null
  new_data: Record<string, unknown> | null
  created_at: string
}

const messages: Record<string, string> = {
  "invalid-organization": "Enter an organization name of up to 100 characters.",
  "organization-failed": "Unable to create the organization. Check that a broker provider is enabled.",
  "invalid-device": "Enter a valid device name and serial number.",
  "device-failed": "Unable to add the device. Check your permissions and serial number.",
  "invalid-broker": "Select a valid broker.",
  "broker-failed": "Unable to change broker. Check your permissions, provider availability, and active credentials.",
  "invalid-device-name": "Enter a device name of up to 100 characters.",
  "rename-failed": "Unable to rename the device. Check your permissions.",
}

export default async function Home({ searchParams }: { searchParams: Promise<{ organization?: string; message?: string }> }) {
  const params = await searchParams
  const supabase = await createClient()
  const user = await requireUser(supabase)
  const platformAdmin = await supabase.rpc("aitronics_org_is_platform_admin")
  if (platformAdmin.error) throw new Error(`Unable to check platform role: ${platformAdmin.error.message}`)

  const { data: organizations, error: organizationsError } = await supabase
    .from("aitronics_org_organizations").select("id, name, broker_provider").order("name")
  if (organizationsError) throw new Error(`Unable to load organizations: ${organizationsError.message}`)
  const orgs: Organization[] = organizations
  const selected = params.organization ? orgs.find((org) => org.id === params.organization) : orgs[0]
  let devices: Device[] = []
  let auditEntries: AuditEntry[] | null = null
  let canManageDevices = false
  let isAdmin = false
  if (selected) {
    const membership = await supabase.from("aitronics_org_members").select("role")
      .eq("organization_id", selected.id).eq("user_id", user.id).is("deleted_at", null).maybeSingle()
    if (membership.error) throw new Error(`Unable to check organization membership: ${membership.error.message}`)
    if (!membership.data) throw new Error("Organization membership is no longer available")
    isAdmin = membership.data.role === "admin"
    canManageDevices = isAdmin || membership.data.role === "manager"
    const result = await supabase.from("aitronics_org_devices")
      .select("id, name, serial_number, status, created_at")
      .eq("organization_id", selected.id).is("deleted_at", null).order("created_at", { ascending: false }).limit(100)
    if (result.error) throw new Error(`Unable to load devices: ${result.error.message}`)
    devices = result.data
    if (isAdmin) {
      const audit = await supabase.from("aitronics_org_audit_logs")
        .select("id, actor_user_id, entity_type, entity_id, action, old_data, new_data, created_at")
        .eq("organization_id", selected.id).order("created_at", { ascending: false }).order("id", { ascending: false }).limit(25)
      if (audit.error) throw new Error(`Unable to load audit events: ${audit.error.message}`)
      auditEntries = audit.data
    }
  }
  const notice = params.message ? messages[params.message] : undefined

  return (
    <div className="min-h-screen md:flex">
      <aside className="border-b border-slate-800 bg-slate-950 p-6 md:min-h-screen md:w-64 md:border-b-0 md:border-r">
        <div className="flex items-center gap-3"><span className="rounded-lg bg-cyan-400 p-2 text-slate-950"><Radio size={20} /></span><div><p className="font-semibold">AItronics</p><p className="text-xs text-slate-400">IoT Cloud</p></div></div>
        <div className="mt-10 flex items-center gap-3 rounded-lg bg-slate-800 px-3 py-2.5 text-sm text-white"><Boxes size={17} /> Devices</div>
        {platformAdmin.data && <Link href="/platform" className="mt-3 block px-3 py-2 text-sm text-cyan-400">Platform administration</Link>}
        <div className="mt-8 border-t border-slate-800 pt-5 text-xs leading-5 text-slate-400"><ShieldCheck size={16} className="mb-2" />Organization-scoped workspace</div>
        <form action={signOut} className="mt-8"><button className="flex items-center gap-2 text-sm text-slate-400 hover:text-white"><LogOut size={16} /> Sign out</button></form>
      </aside>
      <main className="w-full max-w-7xl px-5 py-8 md:px-10">
        <div className="flex flex-wrap items-start justify-between gap-5">
          <div><p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Workspace</p><h1 className="mt-2 text-3xl font-semibold">Device management</h1><p className="mt-2 text-sm text-slate-400">Manage the devices registered to your organization.</p></div>
          {orgs.length > 0 && <form method="get" className="w-full sm:w-64"><label className="label" htmlFor="organization">Organization</label><div className="flex gap-2"><select className="field" id="organization" name="organization" defaultValue={selected?.id ?? ""}><option value="" disabled>Choose organization</option>{orgs.map((org) => <option value={org.id} key={org.id}>{org.name}</option>)}</select><button className="button">View</button></div></form>}
        </div>
        {notice && <p role="alert" className="mt-6 rounded-lg border border-red-900 bg-red-950/40 p-3 text-sm text-red-200">{notice}</p>}
        {params.organization && !selected && <p role="alert" className="mt-6 text-sm text-amber-300">Organization not found or unavailable to your account.</p>}
        <div className="mt-8 grid gap-5 lg:grid-cols-[1fr_320px]">
          <section className="panel overflow-hidden">
            <div className="flex items-center justify-between gap-3 border-b border-slate-800 p-5"><div><h2 className="font-semibold">Registered devices</h2><p className="mt-1 text-xs text-slate-400">Showing up to 100 devices. Connection status is not yet available.</p></div>{selected ? <a className="button whitespace-nowrap" href={`/api/devices/export?organization=${encodeURIComponent(selected.id)}`}>Export CSV</a> : <Boxes className="text-slate-500" size={20} />}</div>
            {!selected ? <p className="p-6 text-sm text-slate-400">Select or create an organization to see its devices.</p> : devices.length === 0 ? <p className="p-6 text-sm text-slate-400">No devices registered yet.</p> : <div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead className="text-xs uppercase text-slate-500"><tr><th className="p-5">Name</th><th className="p-5">Serial number</th><th className="p-5">Status</th><th className="p-5">MQTT</th></tr></thead><tbody>{devices.map((device) => <tr key={device.id} className="border-t border-slate-800"><td className="p-5 font-medium">{device.name}{canManageDevices && <details className="mt-2"><summary className="cursor-pointer text-xs text-cyan-400">Edit name</summary><form action={renameDevice} className="mt-2 space-y-2"><input type="hidden" name="organization" value={selected.id} /><input type="hidden" name="device" value={device.id} /><label className="label" htmlFor={`name-${device.id}`}>Device name</label><input className="field" id={`name-${device.id}`} name="name" defaultValue={device.name} maxLength={100} required /><button className="button">Save</button></form></details>}</td><td className="p-5 text-slate-400">{device.serial_number}</td><td className="p-5 text-slate-400">{device.status}</td><td className="p-5">{canManageDevices ? <IssueCredential deviceId={device.id} /> : <span className="text-slate-500">—</span>}</td></tr>)}</tbody></table></div>}
          </section>
          <div className="space-y-5">
            <section className="panel p-5"><h2 className="flex items-center gap-2 font-semibold"><Building2 size={17} /> Create organization</h2><p className="mt-2 text-xs leading-5 text-slate-400">You become the administrator of the organization you create.</p><form action={createOrganization} className="mt-4 space-y-3"><label className="label" htmlFor="org-name">Name</label><input className="field" id="org-name" name="name" maxLength={100} required /><button className="button w-full">Create organization</button></form></section>
            {selected && <section className="panel p-5"><h2 className="font-semibold">MQTT broker</h2>{isAdmin ? <><p className="mt-2 text-xs leading-5 text-slate-400">Organization admins can choose the broker before credentials are issued.</p><form action={selectBroker} className="mt-4 space-y-3"><input type="hidden" name="organization" value={selected.id} /><label className="label" htmlFor="broker">Provider</label><select className="field" id="broker" name="broker" defaultValue={selected.broker_provider}><option value="emqx">EMQX</option><option value="mosquitto">Mosquitto</option></select><button className="button w-full">Save broker</button></form></> : <p className="mt-2 text-sm text-slate-400">{selected.broker_provider === "emqx" ? "EMQX" : "Mosquitto"}</p>}</section>}
            {selected && canManageDevices && <section className="panel p-5"><h2 className="font-semibold">Register a device</h2><p className="mt-2 text-xs leading-5 text-slate-400">Register a device, then issue its MQTT credential from the device list.</p><form action={createDevice} className="mt-4 space-y-3"><input type="hidden" name="organization" value={selected.id} /><div><label className="label" htmlFor="device-name">Name</label><input className="field" id="device-name" name="name" maxLength={100} required /></div><div><label className="label" htmlFor="serial">Serial number</label><input className="field" id="serial" name="serial" maxLength={100} required /></div><button className="button w-full">Register device</button></form></section>}
          </div>
        </div>
        {auditEntries && <section className="panel mt-5 overflow-hidden"><div className="border-b border-slate-800 p-5"><h2 className="font-semibold">Recent audit events</h2><p className="mt-1 text-xs text-slate-400">Last 25 recorded organization changes; visible to administrators.</p></div>{auditEntries.length === 0 ? <p className="p-5 text-sm text-slate-400">No recorded events.</p> : <ul>{auditEntries.map((event) => <li key={event.id} className="border-t border-slate-800 p-5 text-sm"><p><span className="font-medium">{event.entity_type}</span> {event.action} <span className="text-slate-500">· {event.created_at}</span></p><p className="mt-1 break-all text-xs text-slate-400">Entity: {event.entity_id} · Actor: {event.actor_user_id ?? "System or database administrator"}</p><details className="mt-2"><summary className="cursor-pointer text-xs text-cyan-400">View changes</summary><pre className="mt-2 overflow-auto text-xs text-slate-400">{JSON.stringify({ before: event.old_data, after: event.new_data }, null, 2)}</pre></details></li>)}</ul>}</section>}
      </main>
    </div>
  )
}
