import { lookupCredential } from "@/lib/mqtt/database"
import { allowedDeviceTopic } from "@/lib/mqtt/policy"
import { allow, brokerRequest, deny, identitySchema } from "@/lib/mqtt/webhook"
import { z } from "zod"

export const runtime = "nodejs"
export const dynamic = "force-dynamic"

export async function POST(request: Request) {
  try {
    const body = await brokerRequest(request)
    const parsed = identitySchema.extend({
      action: z.enum(["publish", "subscribe"]),
      topic: z.string().min(1).max(512),
    }).safeParse(body)
    if (!parsed.success) return deny()
    const credential = await lookupCredential(parsed.data.username, parsed.data.clientid)
    if (!credential || !allowedDeviceTopic(credential.organization_id, credential.device_id, parsed.data.action, parsed.data.topic)) return deny()
    return allow()
  } catch (error) {
    console.error("EMQX authorization failed:", error instanceof Error ? error.message : "unknown error")
    return deny()
  }
}
