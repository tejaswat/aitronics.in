import "server-only"

import { isAuthSessionMissingError, type SupabaseClient } from "@supabase/supabase-js"
import { redirect } from "next/navigation"

export async function requireUser(supabase: SupabaseClient) {
  const { data, error } = await supabase.auth.getUser()
  if (error) {
    if (isAuthSessionMissingError(error) || error.status === 401 || error.status === 403) {
      redirect("/login")
    }
    console.error("Unable to verify the user session:", error.message)
    throw new Error("Unable to verify the user session")
  }
  if (!data.user) redirect("/login")
  const { data: approved, error: approvalError } = await supabase.rpc("aitronics_org_is_approved")
  if (approvalError) {
    console.error("Unable to verify AItronics access:", approvalError.message)
    throw new Error("Unable to verify AItronics access")
  }
  if (!approved) redirect("/access-pending")
  return data.user
}
