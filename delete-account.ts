// uniVERSE — delete-account Edge Function
//
// Why this has to be a server-side function: deleting a Supabase Auth
// user requires the service role key, which has full admin access to
// the project. That key must never be shipped to the browser — if it
// were, anyone could use it to bypass every RLS policy in the app.
// This function holds that key as a server-side secret, verifies the
// caller is who they say they are, and only then deletes THEIR OWN
// account — never anyone else's.
//
// Deploy via: Supabase Dashboard → Edge Functions → Create a new
// function → name it "delete-account" → paste this in → Deploy.
// No manual secrets needed — SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY
// are automatically available to every Edge Function in your project.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

Deno.serve(async (req) => {
  const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "authorization, content-type",
  };

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return new Response(JSON.stringify({ error: "Missing authorization" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const userToken = authHeader.replace("Bearer ", "");

    // Step 1 — verify the token is real and find out whose it is.
    // This client uses the caller's own token, so it can only ever
    // confirm the caller's own identity, never impersonate anyone else.
    const callerClient = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
      global: { headers: { Authorization: authHeader } },
    });

    const { data: userData, error: userError } = await callerClient.auth.getUser(userToken);

    if (userError || !userData?.user) {
      return new Response(JSON.stringify({ error: "Invalid session" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const callerId = userData.user.id;

    // Step 2 — delete the account, using admin privileges, targeting
    // ONLY the id we just verified belongs to the caller.
    const adminClient = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
    const { error: deleteError } = await adminClient.auth.admin.deleteUser(callerId);

    if (deleteError) {
      return new Response(JSON.stringify({ error: deleteError.message }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // Deleting the auth.users row cascades automatically to profiles
    // (and from there to everything else) because of the "on delete
    // cascade" set up on profiles.id back in the original schema —
    // no manual cleanup needed here.

    return new Response(JSON.stringify({ success: true }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
