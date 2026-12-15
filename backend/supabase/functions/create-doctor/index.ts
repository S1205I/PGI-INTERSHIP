import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type DoctorPayload = {
  displayName?: unknown;
  email?: unknown;
  phone?: unknown;
  departmentId?: unknown;
  specialty?: unknown;
  experienceYears?: unknown;
  consultationFee?: unknown;
  availableDays?: unknown;
  availabilityStartTime?: unknown;
  availabilityEndTime?: unknown;
  temporaryPassword?: unknown;
};

function response(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isTime(value: unknown): value is string {
  return typeof value === "string" && /^([01]\d|2[0-3]):[0-5]\d$/.test(value);
}

function timeAsMinutes(value: string): number {
  const [hours, minutes] = value.split(":").map(Number);
  return hours * 60 + minutes;
}

function validate(payload: DoctorPayload): string | null {
  const displayName =
    typeof payload.displayName === "string" ? payload.displayName.trim() : "";
  const email =
    typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
  const phone = typeof payload.phone === "string" ? payload.phone.trim() : "";
  const specialty =
    typeof payload.specialty === "string" ? payload.specialty.trim() : "";
  const experienceYears = payload.experienceYears;
  const fee = payload.consultationFee;
  const availableDays = payload.availableDays;
  const password = payload.temporaryPassword;

  if (!displayName || displayName.length > 80) {
    return "Doctor name must be between 1 and 80 characters.";
  }
  if (!emailPattern.test(email) || email.length > 254) {
    return "Enter a valid email address.";
  }
  if (
    !phone ||
    phone.length > 20 ||
    phone.replace(/\D/g, "").length < 7 ||
    phone.replace(/\D/g, "").length > 15
  ) {
    return "Enter a valid phone number.";
  }
  if (
    typeof payload.departmentId !== "string" ||
    !uuidPattern.test(payload.departmentId)
  ) {
    return "Select a valid department.";
  }
  if (!specialty || specialty.length > 120) {
    return "Specialty must be between 1 and 120 characters.";
  }
  if (
    typeof experienceYears !== "number" ||
    !Number.isInteger(experienceYears) ||
    experienceYears < 0 ||
    experienceYears > 60
  ) {
    return "Experience must be between 0 and 60 years.";
  }
  if (
    typeof fee !== "number" ||
    !Number.isFinite(fee) ||
    fee < 0 ||
    fee > 99999999.99 ||
    Math.abs(Math.round(fee * 100) - fee * 100) > 0.0000001
  ) {
    return "Enter a valid consultation fee with up to 2 decimal places.";
  }
  if (
    !Array.isArray(availableDays) ||
    availableDays.length < 1 ||
    availableDays.some((day) => typeof day !== "string" || !days.includes(day)) ||
    new Set(availableDays).size !== availableDays.length
  ) {
    return "Select one or more valid availability days.";
  }
  if (
    !isTime(payload.availabilityStartTime) ||
    !isTime(payload.availabilityEndTime) ||
    timeAsMinutes(payload.availabilityEndTime) <=
      timeAsMinutes(payload.availabilityStartTime)
  ) {
    return "The end time must be after the start time.";
  }
  if (
    typeof password !== "string" ||
    password.length < 12 ||
    password.length > 128 ||
    !/[a-z]/.test(password) ||
    !/[A-Z]/.test(password) ||
    !/\d/.test(password) ||
    !/[^A-Za-z0-9]/.test(password)
  ) {
    return "Generate a strong temporary password before creating the account.";
  }
  return null;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return response({ error: "Method not allowed." }, 405);
  }

  const authorization = request.headers.get("Authorization");
  const token = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) {
    return response({ error: "Sign in as an administrator to continue." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Doctor provisioning is missing required Supabase secrets.");
    return response({ error: "Doctor account creation is not configured." }, 500);
  }

  const client = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data: authData, error: authError } = await client.auth.getUser(token);
  if (authError || !authData.user) {
    return response({ error: "Your session has expired. Sign in again." }, 401);
  }

  const { data: adminProfile, error: profileError } = await client
    .from("users")
    .select("role, active")
    .eq("id", authData.user.id)
    .maybeSingle();
  if (profileError) {
    console.error("Could not verify the doctor provisioning administrator:", profileError);
    return response({ error: "Could not verify administrator access." }, 500);
  }
  if (adminProfile?.role !== "admin" || adminProfile.active !== true) {
    return response({ error: "Only an active administrator can add doctors." }, 403);
  }

  let payloadValue: unknown;
  try {
    payloadValue = await request.json();
  } catch {
    return response({ error: "The doctor details are not valid JSON." }, 400);
  }
  if (
    payloadValue === null ||
    typeof payloadValue !== "object" ||
    Array.isArray(payloadValue)
  ) {
    return response({ error: "The doctor details must be a JSON object." }, 400);
  }
  const payload = payloadValue as DoctorPayload;
  const validationError = validate(payload);
  if (validationError) {
    return response({ error: validationError }, 400);
  }

  const email = (payload.email as string).trim().toLowerCase();
  const { data: createdAuthUser, error: createAuthError } =
    await client.auth.admin.createUser({
      email,
      password: payload.temporaryPassword as string,
      email_confirm: true,
      user_metadata: { display_name: (payload.displayName as string).trim() },
    });
  if (createAuthError || !createdAuthUser.user) {
    const alreadyExists =
      createAuthError?.message.toLowerCase().includes("already") ?? false;
    if (!alreadyExists) {
      console.error("Could not create the doctor authentication account:", createAuthError);
    }
    return response(
      {
        error: alreadyExists
          ? "An account with this email already exists."
          : "Could not create the doctor authentication account.",
      },
      alreadyExists ? 409 : 400,
    );
  }

  const { error: doctorProfileError } = await client.rpc(
    "admin_create_doctor_profile",
    {
      p_doctor_id: createdAuthUser.user.id,
      p_email: email,
      p_display_name: (payload.displayName as string).trim(),
      p_department_id: payload.departmentId,
      p_specialty: (payload.specialty as string).trim(),
      p_phone: (payload.phone as string).trim(),
      p_experience_years: payload.experienceYears,
      p_consultation_fee: payload.consultationFee,
      p_available_days: payload.availableDays,
      p_availability_start_time: payload.availabilityStartTime,
      p_availability_end_time: payload.availabilityEndTime,
    },
  );
  if (doctorProfileError) {
    console.error("Could not save the doctor profile:", doctorProfileError);
    const { error: cleanupError } = await client.auth.admin.deleteUser(
      createdAuthUser.user.id,
    );
    if (cleanupError) {
      console.error("Could not roll back the incomplete doctor account:", cleanupError);
      return response(
        {
          error:
            "The doctor profile could not be saved and the account cleanup failed. Contact support before trying again.",
        },
        500,
      );
    }
    return response(
      { error: "Could not save the doctor profile. No account was kept." },
      400,
    );
  }

  return response({ doctorId: createdAuthUser.user.id }, 201);
});
