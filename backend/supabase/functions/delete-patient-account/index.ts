import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function response(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return response({ error: "Method not allowed." }, 405);
  }

  const token = request.headers
    .get("Authorization")
    ?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) {
    return response({ error: "Sign in to delete your account." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Patient account deletion is missing required Supabase secrets.");
    return response({ error: "Account deletion is not configured." }, 500);
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: authData, error: authError } =
    await serviceClient.auth.getUser(token);
  if (authError || !authData.user?.email) {
    return response({ error: "Your session has expired. Sign in again." }, 401);
  }

  const { data: profile, error: profileError } = await serviceClient
    .from("users")
    .select("role, active")
    .eq("id", authData.user.id)
    .maybeSingle();
  if (profileError) {
    console.error("Could not verify the patient account for deletion:", profileError);
    return response({ error: "Could not verify your patient account." }, 500);
  }
  if (profile?.role !== "patient" || profile.active !== true) {
    return response({ error: "Only an active patient can delete this account." }, 403);
  }

  let payload: unknown;
  try {
    payload = await request.json();
  } catch {
    return response({ error: "Enter your password to continue." }, 400);
  }
  if (
    payload === null ||
    typeof payload !== "object" ||
    Array.isArray(payload) ||
    typeof (payload as { password?: unknown }).password !== "string" ||
    (payload as { password: string }).password.length === 0 ||
    (payload as { password: string }).password.length > 1024
  ) {
    return response({ error: "Enter a valid password to continue." }, 400);
  }

  const password = (payload as { password: string }).password;
  const verificationClient = createClient(supabaseUrl, anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: verificationData, error: verificationError } =
    await verificationClient.auth.signInWithPassword({
      email: authData.user.email,
      password,
    });
  if (verificationError || verificationData.user?.id !== authData.user.id) {
    return response({ error: "The password is incorrect." }, 403);
  }

  const { error: cleanupError } = await serviceClient.rpc(
    "prepare_patient_account_deletion",
    { p_patient_id: authData.user.id },
  );
  if (cleanupError) {
    console.error("Could not prepare patient account deletion:", cleanupError);
    return response({
      error: "Your appointments and profile data could not be removed. Try again.",
    }, 500);
  }

  const { error: deleteAuthError } = await serviceClient.auth.admin.deleteUser(
    authData.user.id,
  );
  if (deleteAuthError) {
    console.error("Could not delete the patient Auth account:", deleteAuthError);
    return response({
      error:
        "Upcoming appointments were cancelled and appointment history was anonymized. Prescriptions and notifications were removed, but account deletion did not finish. You can retry deleting the account.",
    }, 500);
  }

  return response({ deleted: true });
});
