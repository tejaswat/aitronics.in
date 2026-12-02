import { lookupCredential } from "@/lib/mqtt/database"
import { verifyDeviceSecret } from "@/lib/mqtt/policy"
import { allow, brokerRequest, deny, identitySchema } from "@/lib/mqtt/webhook"
import { z } from "zod"

export const runtime = "nodejs"
export const dynamic = "force-dynamic"

export async function POST(request: Request) {
  try {
    const body = await brokerRequest(request)
    const parsed = identitySchema.extend({ password: z.string().length(43) }).safeParse(body)
    if (!parsed.success) return deny()
    const credential = await lookupCredential(parsed.data.username, parsed.data.clientid)
    if (!credential || !verifyDeviceSecret(parsed.data.password, credential.password_hash)) return deny()
    return allow()
  } catch (error) {
    console.error("EMQX authentication failed:", error instanceof Error ? error.message : "unknown error")
    return deny()
  }
}
