import assert from "node:assert/strict"
import { test } from "node:test"

const secret = "test-webhook-secret-12345678901234567890"
const identity = {
  username: "ait-00000000-0000-0000-0000-000000000103",
  clientid: "ait-00000000-0000-0000-0000-000000000102",
}
const prefix = "tenant/00000000-0000-0000-0000-000000000101/device/00000000-0000-0000-0000-000000000102"

async function request(path, body, token = secret) {
  const response = await fetch(`http://127.0.0.1:3000/api/emqx/${path}`, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify(body),
  })
  assert.equal(response.status, 200)
  assert.equal(response.headers.get("cache-control"), "no-store")
  return (await response.json()).result
}

test("broker authenticates only valid credentials and webhook token", async () => {
  assert.equal(await request("authenticate", { ...identity, password: "a".repeat(43) }), "allow")
  assert.equal(await request("authenticate", { ...identity, password: "b".repeat(43) }), "deny")
  assert.equal(await request("authenticate", { ...identity, clientid: "ait-00000000-0000-0000-0000-000000000104", password: "a".repeat(43) }), "deny")
  assert.equal(await request("authenticate", { ...identity, password: "a".repeat(43) }, "wrong"), "deny")
})

test("broker authorizes only exact device topics", async () => {
  assert.equal(await request("authorize", { ...identity, action: "publish", topic: `${prefix}/telemetry` }), "allow")
  assert.equal(await request("authorize", { ...identity, action: "subscribe", topic: `${prefix}/command` }), "allow")
  assert.equal(await request("authorize", { ...identity, action: "subscribe", topic: `${prefix}/#` }), "deny")
  assert.equal(await request("authorize", { ...identity, action: "publish", topic: `${prefix}/command` }), "deny")
  assert.equal(await request("authorize", { ...identity, action: "publish", topic: "tenant/another/device/another/telemetry" }), "deny")
  assert.equal(await request("authorize", { ...identity, action: "publish", topic: "x".repeat(5000) }), "deny")
})
