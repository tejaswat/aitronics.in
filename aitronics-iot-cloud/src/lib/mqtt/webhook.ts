import "server-only"
import { NextResponse } from "next/server"
import { z } from "zod"
import { equalSecrets } from "./policy"

export const deny = () => NextResponse.json({ result: "deny" }, { headers: { "Cache-Control": "no-store" } })
export const allow = () => NextResponse.json({ result: "allow", is_superuser: false }, { headers: { "Cache-Control": "no-store" } })

export async function brokerRequest(request: Request) {
  const secret = process.env.EMQX_WEBHOOK_SECRET
  if (!secret || secret.length < 32) throw new Error("EMQX_WEBHOOK_SECRET must be at least 32 characters")
  const supplied = request.headers.get("authorization") ?? ""
  if (!equalSecrets(supplied, `Bearer ${secret}`)) return null

  const reader = request.body?.getReader()
  if (!reader) return null
  const chunks: Uint8Array[] = []
  let length = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    length += value.byteLength
    if (length > 4096) {
      await reader.cancel()
      return null
    }
    chunks.push(value)
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8")) as unknown
  } catch (error) {
    if (error instanceof SyntaxError) return null
    throw error
  }
}

export const identitySchema = z.object({
  username: z.string().regex(/^ait-[0-9a-f-]{36}$/),
  clientid: z.string().regex(/^ait-[0-9a-f-]{36}$/),
})
