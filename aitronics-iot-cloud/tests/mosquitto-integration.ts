import assert from "node:assert/strict"
import { randomUUID } from "node:crypto"
import { connectAsync } from "mqtt"
import { checkMosquittoReady, provisionMosquitto } from "../src/lib/mqtt/mosquitto"

async function main() {
  const url = process.env.MOSQUITTO_ADMIN_URL
  if (!url) throw new Error("MOSQUITTO_ADMIN_URL is required")
  if (process.env.TEST_UNSAFE_DEFAULTS === "true") {
    await assert.rejects(checkMosquittoReady(), /default publish and subscribe ACLs must deny/)
    console.log("Unsafe Mosquitto defaults rejected")
    return
  }
  await checkMosquittoReady()
  const username = `ait-${randomUUID()}`
  const clientId = `ait-${randomUUID()}`
  const password = "a".repeat(43)
  const topicPrefix = `tenant/${randomUUID()}/device/${randomUUID()}`
  await provisionMosquitto({ username, clientId, password, topicPrefix })

  const observer = await connectAsync(url, {
    username: process.env.MOSQUITTO_ADMIN_USERNAME,
    password: process.env.MOSQUITTO_ADMIN_PASSWORD,
    clientId: `ait-observer-${randomUUID()}`,
    reconnectPeriod: 0,
    connectTimeout: 5000,
  })
  const device = await connectAsync(url, { username, password, clientId, reconnectPeriod: 0, connectTimeout: 5000 })
  try {
    await observer.subscribeAsync("#", { qos: 1 })
    const messages: string[] = []
    observer.on("message", (topic) => messages.push(topic))
    const permitted = await device.subscribeAsync(`${topicPrefix}/command`, { qos: 1 })
    assert.notEqual(permitted[0].qos, 128)
    await assert.rejects(device.subscribeAsync(`${topicPrefix}/#`, { qos: 1 }))
    await assert.rejects(device.subscribeAsync(`tenant/${randomUUID()}/device/${randomUUID()}/command`, { qos: 1 }))
    await device.publishAsync(`${topicPrefix}/telemetry`, "test", { qos: 1 })
    await device.publishAsync(`${topicPrefix}/command`, "forbidden", { qos: 1 })
    await device.publishAsync(`tenant/${randomUUID()}/device/${randomUUID()}/telemetry`, "forbidden", { qos: 1 })
    await new Promise((resolve) => setTimeout(resolve, 500))
    assert.deepEqual(messages, [`${topicPrefix}/telemetry`])
  } finally {
    await device.endAsync(true)
    await observer.endAsync(true)
  }
  await assert.rejects(connectAsync(url, {
    username, password, clientId: `ait-${randomUUID()}`, reconnectPeriod: 0, connectTimeout: 5000,
  }))
  console.log("Mosquitto provisioning and topic isolation passed")
}

main().catch((error) => {
  console.error(error)
  process.exitCode = 1
})
