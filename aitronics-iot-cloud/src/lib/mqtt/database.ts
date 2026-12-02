import "server-only"
import { Pool } from "../../../node_modules/@types/pg"

type Credential = { password_hash: string; organization_id: string; device_id: string }

let pool: Pool | undefined

export async function lookupCredential(username: string, clientId: string): Promise<Credential | null> {
  const connectionString = process.env.MQTT_DATABASE_URL
  if (!connectionString) throw new Error("MQTT_DATABASE_URL is not configured")
  pool ??= new Pool({
    connectionString,
    max: 5,
    connectionTimeoutMillis: 3000,
    idleTimeoutMillis: 30000,
    query_timeout: 3000,
  })
  const result = await pool.query<Credential>(
    "select password_hash, organization_id, device_id from public.aitronics_org_mqtt_lookup($1, $2)",
    [username, clientId]
  )
  return result.rows[0] ?? null
}
