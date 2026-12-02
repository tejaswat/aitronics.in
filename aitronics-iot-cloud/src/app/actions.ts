"use server"

import { redirect } from "next/navigation"
import { randomBytes } from "node:crypto"
import { z } from "zod"
import { hashSecret } from "@/lib/mqtt/policy"
import { checkMosquittoReady, provisionMosquitto } from "@/lib/mqtt/mosquitto"
import { createClient } from "@/lib/supabase/server"
import { requireUser } from "@/lib/supabase/require-user"

function message(code: string): never {
  redirect(`/?message=${encodeURIComponent(code)}`)
}

export async function signIn(formData: FormData) {
  const parsed = z.object({
    email: z.string().email().max(254),
    password: z.string().min(1).max(1024),
  }).safeParse(Object.fromEntries(formData))
  if (!parsed.success) redirect("/login?error=invalid")

  const supabase = await createClient()
  const { error } = await supabase.auth.signInWithPassword(parsed.data)
  if (error) redirect("/login?error=signin")
  redirect("/")
}

export async function signOut() {
  const supabase = await createClient()
  const { error } = await supabase.auth.signOut()
  if (error) throw new Error(`Sign out failed: ${error.message}`)
  redirect("/login")
}

export async function createOrganization(formData: FormData) {
  const parsed = z.string().trim().min(1).max(100).safeParse(formData.get("name"))
  if (!parsed.success) message("invalid-organization")
  const supabase = await createClient()
  await requireUser(supabase)
  const { data, error } = await supabase.rpc("aitronics_org_create_organization", { organization_name: parsed.data })
  if (error) {
    console.error("Failed to create organization:", error.message)
    message("organization-failed")
  }
  redirect(`/?organization=${encodeURIComponent(data)}`)
}

export async function createDevice(formData: FormData) {
  const schema = z.object({
    organization: z.string().uuid(),
    name: z.string().trim().min(1).max(100),
    serial: z.string().trim().min(1).max(100),
  })
  const parsed = schema.safeParse(Object.fromEntries(formData))
  if (!parsed.success) message("invalid-device")
  const supabase = await createClient()
  await requireUser(supabase)
  const { error } = await supabase.from("aitronics_org_devices").insert({
    organization_id: parsed.data.organization,
    name: parsed.data.name,
    serial_number: parsed.data.serial,
  })
  if (error) {
    console.error("Failed to create device:", error.message)
    redirect(`/?organization=${encodeURIComponent(parsed.data.organization)}&message=device-failed`)
  }
  redirect(`/?organization=${encodeURIComponent(parsed.data.organization)}`)
}

export async function renameDevice(formData: FormData) {
  const parsed = z.object({
    organization: z.string().uuid(),
    device: z.string().uuid(),
    name: z.string().trim().min(1).max(100),
  }).safeParse(Object.fromEntries(formData))
  if (!parsed.success) message("invalid-device-name")
  const supabase = await createClient()
  await requireUser(supabase)
  const { data, error } = await supabase.from("aitronics_org_devices")
    .update({ name: parsed.data.name })
    .eq("id", parsed.data.device)
    .eq("organization_id", parsed.data.organization)
    .is("deleted_at", null)
    .select("id").maybeSingle()
  const organization = encodeURIComponent(parsed.data.organization)
  if (error || !data) {
    if (error) console.error("Failed to rename device:", error.message)
    redirect(`/?organization=${organization}&message=rename-failed`)
  }
  redirect(`/?organization=${organization}`)
}

export type CredentialState = {
  error?: string
  credential?: { username: string; clientId: string; topicPrefix: string; password: string }
}

export async function selectBroker(formData: FormData) {
  const parsed = z.object({
    organization: z.string().uuid(),
    broker: z.enum(["emqx", "mosquitto"]),
  }).safeParse(Object.fromEntries(formData))
  if (!parsed.success) message("invalid-broker")
  const supabase = await createClient()
  await requireUser(supabase)
  const { error } = await supabase.rpc("aitronics_org_set_broker", {
    target_org: parsed.data.organization,
    provider: parsed.data.broker,
  })
  const organization = encodeURIComponent(parsed.data.organization)
  if (error) {
    console.error("Failed to select MQTT broker:", error.message)
    redirect(`/?organization=${organization}&message=broker-failed`)
  }
  redirect(`/?organization=${organization}`)
}

export async function issueDeviceCredential(_state: CredentialState, formData: FormData): Promise<CredentialState> {
  const parsed = z.string().uuid().safeParse(formData.get("device"))
  if (!parsed.success) return { error: "Invalid device." }
  const supabase = await createClient()
  await requireUser(supabase)
  const device = await supabase.from("aitronics_org_devices")
    .select("organization_id").eq("id", parsed.data).maybeSingle()
  if (device.error) {
    console.error("Failed to load device for credential issuance:", device.error.message)
    return { error: "Could not load the device." }
  }
  if (!device.data) return { error: "Device not found or permission denied." }
  const membership = await supabase.rpc("aitronics_org_is_member", {
    target_org: device.data.organization_id,
    allowed_roles: ["admin", "manager"],
  })
  if (membership.error) {
    console.error("Failed to check credential permissions:", membership.error.message)
    return { error: "Could not check your permissions." }
  }
  if (!membership.data) return { error: "Device not found or permission denied." }
  const organization = await supabase.from("aitronics_org_organizations")
    .select("broker_provider").eq("id", device.data.organization_id).single()
  if (organization.error) {
    console.error("Failed to load broker selection:", organization.error.message)
    return { error: "Could not load the broker selection." }
  }
  const broker = z.enum(["emqx", "mosquitto"]).safeParse(organization.data.broker_provider)
  if (!broker.success) return { error: "Invalid broker configuration." }
  if (broker.data === "mosquitto") {
    try {
      await checkMosquittoReady()
    } catch (error) {
      console.error("Mosquitto readiness check failed:", error instanceof Error ? error.message : "unknown error")
      return { error: "Mosquitto is unavailable or not configured securely. Contact a platform administrator." }
    }
  }
  const password = randomBytes(32).toString("base64url")
  const { data, error } = await supabase.rpc("aitronics_org_issue_mqtt_credential", {
    target_device: parsed.data,
    credential_hash: hashSecret(password),
    expected_broker: broker.data,
  })
  if (error) {
    console.error("Failed to issue MQTT credential:", error.message)
    return { error: error.code === "23505" ? "This device already has a credential." : "Could not issue a credential. Check your permissions and broker availability." }
  }
  const result = z.object({
    username: z.string(),
    clientId: z.string(),
    topicPrefix: z.string(),
    broker: z.enum(["emqx", "mosquitto"]),
  }).safeParse(data)
  if (!result.success) {
    console.error("Invalid response from MQTT credential issuance")
    return { error: "Credential was created but could not be displayed. Contact an administrator." }
  }
  if (result.data.broker === "mosquitto") {
    try {
      await provisionMosquitto({ ...result.data, password })
    } catch (error) {
      console.error("Mosquitto provisioning failed:", error instanceof Error ? error.message : "unknown error")
      return { error: "Mosquitto provisioning was not confirmed. Contact a platform administrator to reconcile the device before retrying." }
    }
  }
  return { credential: { ...result.data, password } }
}
