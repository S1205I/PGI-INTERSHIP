import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type AdminPayload = {
  email?: unknown;
  displayName?: unknown;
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
    return response({ error: "Sign in as an administrator to continue." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Admin provisioning is missing required Supabase secrets.");
    return response({ error: "Administrator provisioning is not configured." }, 500);
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: authData, error: authError } =
    await serviceClient.auth.getUser(token);
  if (authError || !authData.user) {
    return response({ error: "Your session has expired. Sign in again." }, 401);
  }

  const { data: callerProfile, error: profileError } = await serviceClient
    .from("users")
    .select("role, active")
    .eq("id", authData.user.id)
    .maybeSingle();
  if (profileError) {
    console.error("Could not verify the administrator provisioning caller.");
    return response({ error: "Could not verify administrator access." }, 500);
  }
  if (callerProfile?.role !== "admin" || callerProfile.active !== true) {
    return response(
      { error: "Only an active administrator can invite another administrator." },
      403,
    );
  }

  let payloadValue: unknown;
  try {
    payloadValue = await request.json();
  } catch {
    return response({ error: "Enter valid administrator details." }, 400);
  }
  if (
    payloadValue === null ||
    typeof payloadValue !== "object" ||
    Array.isArray(payloadValue)
  ) {
    return response({ error: "Administrator details must be a JSON object." }, 400);
  }

  const payload = payloadValue as AdminPayload;
  const email =
    typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
  const displayName =
    typeof payload.displayName === "string" ? payload.displayName.trim() : "";
  if (
    email.length > 254 ||
    !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
  ) {
    return response({ error: "Enter a valid administrator email address." }, 400);
  }
  if (!displayName || displayName.length > 80) {
    return response(
      { error: "Administrator name must be between 1 and 80 characters." },
      400,
    );
  }

  const { data: inviteData, error: inviteError } =
    await serviceClient.auth.admin.inviteUserByEmail(email, {
      data: { display_name: displayName },
    });
  if (inviteError) {
    console.error("Could not invite the administrator account.");
    return response(
      {
        error:
          "Could not send the administrator invitation. Check Supabase email delivery settings and try again later.",
      },
      502,
    );
  }
  const invitedUser = inviteData.user;
  if (!invitedUser) {
    console.error("The administrator invitation returned no Auth user.");
    return response({ error: "Could not create the administrator invitation." }, 500);
  }

  const { data: promotedProfile, error: promotionError } = await serviceClient
    .from("users")
    .update({
      display_name: displayName,
      role: "admin",
      active: true,
    })
    .eq("id", invitedUser.id)
    .eq("role", "patient")
    .select("id")
    .maybeSingle();
  if (promotionError || !promotedProfile) {
    console.error("Could not assign the administrator role to the invited account.");
    const { error: cleanupError } = await serviceClient.auth.admin.deleteUser(
      invitedUser.id,
    );
    if (cleanupError) {
      console.error("Could not clean up the incomplete administrator invitation.");
      return response(
        {
          error:
            "The administrator invitation could not be completed or rolled back. Contact support.",
        },
        500,
      );
    }
    return response(
      { error: "Could not complete the administrator invitation. No account was kept." },
      500,
    );
  }

  const { error: patientProfileError } = await serviceClient
    .from("patients")
    .delete()
    .eq("id", invitedUser.id);
  if (patientProfileError) {
    console.error("Could not remove the temporary patient profile.");
    const { error: cleanupError } = await serviceClient.auth.admin.deleteUser(
      invitedUser.id,
    );
    if (cleanupError) {
      console.error("Could not clean up the incomplete administrator invitation.");
      return response(
        {
          error:
            "The administrator invitation could not be completed or rolled back. Contact support.",
        },
        500,
      );
    }
    return response(
      { error: "Could not complete the administrator invitation. No account was kept." },
      500,
    );
  }

  return response({ invited: true }, 201);
});
