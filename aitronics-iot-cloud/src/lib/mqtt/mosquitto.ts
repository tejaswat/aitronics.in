import "server-only"
import { randomUUID } from "node:crypto"
import { connectAsync, type MqttClient } from "mqtt"
import { z } from "zod"

const requestTopic = "$CONTROL/dynamic-security/v1"
const responseTopic = "$CONTROL/dynamic-security/v1/response"

function config() {
  const url = process.env.MOSQUITTO_ADMIN_URL
  const username = process.env.MOSQUITTO_ADMIN_USERNAME
  const password = process.env.MOSQUITTO_ADMIN_PASSWORD
  if (!url || !username || !password) throw new Error("Mosquitto administrator configuration is missing")
  const parsed = new URL(url)
  if (parsed.protocol !== "mqtts:" || parsed.username || parsed.password || parsed.pathname !== "") {
    throw new Error("MOSQUITTO_ADMIN_URL must be an mqtts URL without embedded credentials or a path")
  }
  return { url, username, password }
}

const responseSchema = z.object({
  responses: z.array(z.object({
    command: z.string(),
    correlationData: z.string().optional(),
    error: z.string().optional(),
    data: z.unknown().optional(),
  })),
})

async function command(client: MqttClient, name: string, fields: Record<string, unknown> = {}) {
  const correlation = randomUUID()
  return new Promise<z.infer<typeof responseSchema>["responses"][number]>((resolve, reject) => {
    const timer = setTimeout(() => {
      client.off("message", onMessage)
      reject(new Error("Mosquitto control request timed out"))
    }, 5000)
    const onMessage = (topic: string, payload: Buffer) => {
      if (topic !== responseTopic) return
      let raw: unknown
      try {
        raw = JSON.parse(payload.toString("utf8"))
      } catch {
        return
      }
      const parsed = responseSchema.safeParse(raw)
      if (!parsed.success) return
      const result = parsed.data.responses.find((item) => item.correlationData === correlation && item.command === name)
      if (!result) return
      clearTimeout(timer)
      client.off("message", onMessage)
      if (result.error) reject(new Error(`Mosquitto ${name} failed: ${result.error}`))
      else resolve(result)
    }
    client.on("message", onMessage)
    client.publish(requestTopic, JSON.stringify({ commands: [{ command: name, ...fields, correlationData: correlation }] }), { qos: 1 }, (error) => {
      if (error) {
        clearTimeout(timer)
        client.off("message", onMessage)
        reject(error)
      }
    })
  })
}

async function withControl<T>(operation: (client: MqttClient) => Promise<T>): Promise<T> {
  const { url, username, password } = config()
  const client = await connectAsync(url, {
    username, password,
    clientId: `ait-admin-${randomUUID()}`,
    reconnectPeriod: 0,
    connectTimeout: 5000,
    rejectUnauthorized: true,
  })
  try {
    await client.subscribeAsync(responseTopic, { qos: 1 })
    return await operation(client)
  } finally {
    await client.endAsync(true)
  }
}

async function checkDefaults(client: MqttClient) {
  const defaults = await command(client, "getDefaultACLAccess")
  const aclSchema = z.object({ acls: z.array(z.object({ acltype: z.string(), allow: z.boolean() })) })
  const parsed = aclSchema.safeParse(defaults.data)
  if (!parsed.success || !["publishClientSend", "publishClientReceive", "subscribe"].every(
    (kind) => {
      const matches = parsed.data.acls.filter((acl) => acl.acltype === kind)
      return matches.length === 1 && !matches[0].allow
    }
  )) throw new Error("Mosquitto default publish and subscribe ACLs must deny access")
}

export async function checkMosquittoReady() {
  await withControl(checkDefaults)
}

export async function provisionMosquitto(credential: {
  username: string
  clientId: string
  password: string
  topicPrefix: string
}) {
  await withControl(async (client) => {
    await checkDefaults(client)
    const role = `ait-role-${credential.username}`
    await command(client, "createRole", {
      rolename: role,
      acls: [
        ...["telemetry", "alarm", "event"].map((suffix) => ({
          acltype: "publishClientSend", topic: `${credential.topicPrefix}/${suffix}`, allow: true,
        })),
        { acltype: "subscribeLiteral", topic: `${credential.topicPrefix}/command`, allow: true },
        { acltype: "publishClientReceive", topic: `${credential.topicPrefix}/command`, allow: true },
      ],
    })
    await command(client, "createClient", {
      username: credential.username,
      clientid: credential.clientId,
      password: credential.password,
      roles: [{ rolename: role }],
    })
  })
}
