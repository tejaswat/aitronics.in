"use server"

import { redirect } from "next/navigation"
import { randomUUID } from "node:crypto"
import { z } from "zod"
import { lookupCredential } from "@/lib/mqtt/database"
import { checkMosquittoReady } from "@/lib/mqtt/mosquitto"
import { createClient } from "@/lib/supabase/server"
import { requireUser } from "@/lib/supabase/require-user"

export async function changePlatformSettings(formData: FormData) {
  const action = z.enum(["approve", "revoke", "grant-admin", "remove-admin", "enable-broker", "disable-broker"])
    .safeParse(formData.get("action"))
  if (!action.success) redirect("/platform?message=invalid")
  const isBroker = action.data === "enable-broker" || action.data === "disable-broker"
  const target = isBroker
    ? z.enum(["emqx", "mosquitto"]).safeParse(formData.get("target"))
    : z.string().uuid().safeParse(formData.get("target"))
  if (!target.success) redirect("/platform?message=invalid")

  const supabase = await createClient()
  await requireUser(supabase)
  let result
  if (isBroker) {
    result = await supabase.rpc("aitronics_org_set_provider_availability", {
      provider: target.data, enabled: action.data === "enable-broker",
    })
  } else if (action.data === "approve" || action.data === "revoke") {
    result = await supabase.rpc("aitronics_org_set_user_approval", {
      target_user: target.data, approved: action.data === "approve",
    })
  } else {
    result = await supabase.rpc("aitronics_org_set_platform_admin", {
      target_user: target.data, enabled: action.data === "grant-admin",
    })
  }
  if (result.error) {
    console.error("Platform administration action failed:", result.error.message)
    redirect("/platform?message=failed")
  }
  redirect("/platform?message=saved")
}

export async function changeOrganizationStatus(formData: FormData) {
  const parsed = z.object({
    organization: z.string().uuid(),
    action: z.enum(["suspend", "reactivate"]),
  }).safeParse(Object.fromEntries(formData))
  if (!parsed.success) redirect("/platform?message=invalid")
  const supabase = await createClient()
  await requireUser(supabase)
  const { error } = await supabase.rpc("aitronics_org_set_organization_suspended", {
    target_org: parsed.data.organization,
    suspended: parsed.data.action === "suspend",
  })
  if (error) {
    console.error("Organization status change failed:", error.message)
    redirect("/platform?message=organization-failed")
  }
  redirect("/platform?message=saved")
}

export async function testBrokerConnection(formData: FormData) {
  const provider = z.enum(["emqx", "mosquitto"]).safeParse(formData.get("provider"))
  if (!provider.success) redirect("/platform?message=invalid")
  const supabase = await createClient()
  await requireUser(supabase)
  const admin = await supabase.rpc("aitronics_org_is_platform_admin")
  if (admin.error) throw new Error(`Unable to verify platform administration: ${admin.error.message}`)
  if (!admin.data) redirect("/")

  let success = false
  try {
    if (provider.data === "mosquitto") {
      await checkMosquittoReady()
    } else {
      if (!process.env.EMQX_WEBHOOK_SECRET || process.env.EMQX_WEBHOOK_SECRET.length < 32) {
        throw new Error("EMQX webhook secret is missing or too short")
      }
      const username = `ait-${randomUUID()}`
      const clientId = `ait-${randomUUID()}`
      if (await lookupCredential(username, clientId)) throw new Error("Unexpected credential match")
    }
    success = true
  } catch (error) {
    console.error(`${provider.data} readiness check failed:`, error instanceof Error ? error.name : "unknown error")
  }
  redirect(`/platform?message=${provider.data}-${success ? "check-ok" : "check-failed"}`)
}
