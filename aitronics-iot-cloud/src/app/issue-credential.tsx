"use client"

import { useActionState } from "react"
import { issueDeviceCredential, type CredentialState } from "./actions"

const initialState: CredentialState = {}

export default function IssueCredential({ deviceId }: { deviceId: string }) {
  const [state, action, pending] = useActionState(issueDeviceCredential, initialState)
  return (
    <div>
      {state.credential ? (
        <div className="space-y-1 text-xs text-slate-300" role="status">
          <p className="font-semibold text-amber-300">Save this password now. It cannot be shown again.</p>
          <p>Username: <code className="break-all">{state.credential.username}</code></p>
          <p>Client ID: <code className="break-all">{state.credential.clientId}</code></p>
          <p>Password: <code className="break-all">{state.credential.password}</code></p>
          <p>Topic prefix: <code className="break-all">{state.credential.topicPrefix}</code></p>
        </div>
      ) : (
        <form action={action}>
          <input type="hidden" name="device" value={deviceId} />
          <button type="submit" disabled={pending} className="text-xs text-cyan-400 hover:text-cyan-300 disabled:text-slate-500">
            {pending ? "Issuing..." : "Issue MQTT credential"}
          </button>
        </form>
      )}
      {state.error && <p role="alert" className="mt-2 text-xs text-red-300">{state.error}</p>}
    </div>
  )
}
