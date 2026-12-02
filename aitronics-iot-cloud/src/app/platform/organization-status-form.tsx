"use client"

import { changeOrganizationStatus } from "./actions"

export default function OrganizationStatusForm({ id, name, suspended }: { id: string; name: string; suspended: boolean }) {
  return <form action={changeOrganizationStatus} onSubmit={(event) => {
    if (!window.confirm(`${suspended ? "Reactivate" : "Suspend"} organization "${name}"?`)) event.preventDefault()
  }}>
    <input type="hidden" name="organization" value={id} />
    <button className="button" name="action" value={suspended ? "reactivate" : "suspend"}>{suspended ? "Reactivate" : "Suspend"}</button>
  </form>
}
