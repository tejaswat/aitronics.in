import { createHash, timingSafeEqual } from "node:crypto"

export function hashSecret(secret: string): string {
  return createHash("sha256").update(secret, "utf8").digest("hex")
}

export function equalSecrets(left: string, right: string): boolean {
  return timingSafeEqual(Buffer.from(hashSecret(left), "hex"), Buffer.from(hashSecret(right), "hex"))
}

export function verifyDeviceSecret(secret: string, storedHash: string): boolean {
  if (!/^[0-9a-f]{64}$/.test(storedHash) || !/^[A-Za-z0-9_-]{43}$/.test(secret)) return false
  return timingSafeEqual(Buffer.from(hashSecret(secret), "hex"), Buffer.from(storedHash, "hex"))
}

export function allowedDeviceTopic(
  organizationId: string,
  deviceId: string,
  action: string,
  topic: string
): boolean {
  const prefix = `tenant/${organizationId}/device/${deviceId}`
  if (action === "publish") return ["telemetry", "alarm", "event"].some((suffix) => topic === `${prefix}/${suffix}`)
  return action === "subscribe" && topic === `${prefix}/command`
}
