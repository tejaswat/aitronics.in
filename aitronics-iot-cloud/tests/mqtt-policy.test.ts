import assert from "node:assert/strict"
import { randomBytes } from "node:crypto"
import { test } from "node:test"
import { allowedDeviceTopic, equalSecrets, hashSecret, verifyDeviceSecret } from "../src/lib/mqtt/policy"

test("only the correct generated credential verifies", () => {
  const password = randomBytes(32).toString("base64url")
  const hash = hashSecret(password)
  assert.equal(verifyDeviceSecret(password, hash), true)
  assert.equal(verifyDeviceSecret(randomBytes(32).toString("base64url"), hash), false)
  assert.equal(verifyDeviceSecret("invalid", hash), false)
  assert.equal(verifyDeviceSecret(password, "invalid"), false)
  assert.equal(equalSecrets("secret-one", "secret-one"), true)
  assert.equal(equalSecrets("secret-one", "secret-two"), false)
})

test("device topics allow only exact tenant and device operations", () => {
  const prefix = "tenant/org-a/device/device-a"
  for (const suffix of ["telemetry", "alarm", "event"]) {
    assert.equal(allowedDeviceTopic("org-a", "device-a", "publish", `${prefix}/${suffix}`), true)
  }
  assert.equal(allowedDeviceTopic("org-a", "device-a", "subscribe", `${prefix}/command`), true)
  for (const [action, topic] of [
    ["subscribe", `${prefix}/#`],
    ["subscribe", `${prefix}/telemetry`],
    ["publish", `${prefix}/command`],
    ["publish", "tenant/org-b/device/device-a/telemetry"],
    ["publish", "tenant/org-a/device/device-b/telemetry"],
    ["subscribe", `$share/group/${prefix}/command`],
    ["invalid", `${prefix}/command`],
  ]) {
    assert.equal(allowedDeviceTopic("org-a", "device-a", action, topic), false)
  }
})
