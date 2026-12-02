import { z } from "zod"
import { deviceCsv, type ExportDevice } from "@/lib/devices/export"
import { createClient } from "@/lib/supabase/server"
import { requireUser } from "@/lib/supabase/require-user"

export const dynamic = "force-dynamic"
export const runtime = "nodejs"

export async function GET(request: Request) {
  const organization = z.string().uuid().safeParse(new URL(request.url).searchParams.get("organization"))
  if (!organization.success) return new Response("Invalid organization.", { status: 400 })

  const supabase = await createClient()
  await requireUser(supabase)
  const accessible = await supabase.from("aitronics_org_organizations")
    .select("id").eq("id", organization.data).maybeSingle()
  if (accessible.error) {
    console.error("Failed to check export access:", accessible.error.message)
    return new Response("Unable to check access.", { status: 500 })
  }
  if (!accessible.data) return new Response("Organization not found.", { status: 404 })

  async function fetchPage(afterId?: string): Promise<ExportDevice[]> {
    let query = supabase.from("aitronics_org_devices")
      .select("id, name, serial_number, status, created_at")
      .eq("organization_id", organization.data).is("deleted_at", null)
      .order("id").limit(500)
    if (afterId) query = query.gt("id", afterId)
    const { data, error } = await query
    if (error) throw new Error(`Unable to export devices: ${error.message}`)
    return data
  }

  let firstPage: ExportDevice[]
  try {
    firstPage = await fetchPage()
  } catch (error) {
    console.error("Failed to start device export:", error)
    return new Response("Unable to export devices.", { status: 500 })
  }

  const iterator = deviceCsv(firstPage, fetchPage)
  const encoder = new TextEncoder()
  const stream = new ReadableStream<Uint8Array>({
    async pull(controller) {
      try {
        const next = await iterator.next()
        if (next.done) controller.close()
        else controller.enqueue(encoder.encode(next.value))
      } catch (error) {
        console.error("Device export failed:", error)
        controller.error(error)
      }
    },
    async cancel() {
      await iterator.return(undefined)
    },
  })

  return new Response(stream, {
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": 'attachment; filename="aitronics-devices.csv"',
      "Cache-Control": "private, no-store",
      "X-Content-Type-Options": "nosniff",
    },
  })
}
