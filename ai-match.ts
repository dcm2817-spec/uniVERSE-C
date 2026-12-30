// uniVERSE — ai-match Edge Function
//
// Computes AI-ranked connection suggestions for the calling user.
// Cost control: results are cached in ai_match_scores. If the caller's
// scores were generated in the last 24 hours, this returns the cached
// set instantly with no AI call at all. Only when they're stale does
// it actually call the AI and pay for a real request. This is what
// keeps "open Connect tab" from meaning "spend money every time."
//
// Deploy via: Supabase Dashboard → Edge Functions → Create a new
// function → name it "ai-match" → paste this in → Deploy.
// Then add ONE secret: Edge Functions → ai-match → Secrets →
// ANTHROPIC_API_KEY (get one at console.anthropic.com — this is
// billed to your own Anthropic account, separate from Supabase).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const ANTHROPIC_API_KEY = Deno.env.get("ANTHROPIC_API_KEY");

const STALE_AFTER_MS = 24 * 60 * 60 * 1000; // 24 hours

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

    const callerClient = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
      global: { headers: { Authorization: authHeader } },
    });
    const userToken = authHeader.replace("Bearer ", "");
    const { data: userData, error: userError } = await callerClient.auth.getUser(userToken);

    if (userError || !userData?.user) {
      return new Response(JSON.stringify({ error: "Invalid session" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const myId = userData.user.id;
    const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

    // ---------- Check cache first ----------
    const { data: cached } = await admin
      .from("ai_match_scores")
      .select("matched_profile_id, score, reason, generated_at")
      .eq("profile_id", myId)
      .order("score", { ascending: false });

    const newestGeneratedAt = (cached || []).reduce(function (max, row) {
      const t = new Date(row.generated_at).getTime();
      return t > max ? t : max;
    }, 0);

    const isFresh = cached && cached.length > 0 && (Date.now() - newestGeneratedAt) < STALE_AFTER_MS;

    if (isFresh) {
      const matchedIds = cached.map((r) => r.matched_profile_id);
      const { data: profiles } = await admin
        .from("profiles")
        .select("id, full_name, school_name, avatar_url")
        .in("id", matchedIds);

      const results = cached.map((r) => {
        const p = (profiles || []).find((pr) => pr.id === r.matched_profile_id);
        return { ...r, profile: p || null };
      }).filter((r) => r.profile);

      return new Response(JSON.stringify({ matches: results, fromCache: true }), {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // ---------- Stale or missing — recompute ----------
    const { data: myProfile } = await admin
      .from("profiles")
      .select("id, full_name, school_id, school_name, faculty, department, level")
      .eq("id", myId)
      .single();

    const { data: myInterestRows } = await admin
      .from("profile_interests")
      .select("interests(name)")
      .eq("profile_id", myId);
    const myInterests = (myInterestRows || []).map((r) => r.interests?.name).filter(Boolean);

    // Candidate pool: same school, excluding self, capped for cost.
    const { data: candidates } = await admin
      .from("profiles")
      .select("id, full_name, school_name, faculty, department, level")
      .eq("school_id", myProfile?.school_id || "")
      .neq("id", myId)
      .limit(25);

    if (!candidates || candidates.length === 0) {
      return new Response(JSON.stringify({ matches: [], fromCache: false }), {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const candidateIds = candidates.map((c) => c.id);
    const { data: candidateInterestRows } = await admin
      .from("profile_interests")
      .select("profile_id, interests(name)")
      .in("profile_id", candidateIds);

    const interestsByCandidate = {};
    (candidateInterestRows || []).forEach((r) => {
      if (!r.interests?.name) return;
      if (!interestsByCandidate[r.profile_id]) interestsByCandidate[r.profile_id] = [];
      interestsByCandidate[r.profile_id].push(r.interests.name);
    });

    const candidateLines = candidates.map((c) =>
      c.id + ": " + c.full_name +
      " | department: " + (c.department || "unknown") +
      " | level: " + (c.level || "unknown") +
      " | interests: " + (interestsByCandidate[c.id] || []).join(", ")
    ).join("\n");

    const prompt =
      "A student on a campus networking app wants suggested connections.\n\n" +
      "Their profile:\n" +
      "Department: " + (myProfile?.department || "unknown") + "\n" +
      "Level: " + (myProfile?.level || "unknown") + "\n" +
      "Interests: " + myInterests.join(", ") + "\n\n" +
      "Candidates (id: name | department | level | interests):\n" +
      candidateLines + "\n\n" +
      "Pick up to 8 candidates most worth suggesting, ranked best first. " +
      "Score each from 0 to 1. Give a short reason (under 12 words) per match, " +
      "grounded in what they actually share (same department, same interest, etc). " +
      "Respond with ONLY valid JSON, no markdown, no prose, in this exact shape:\n" +
      '[{"id": "uuid", "score": 0.9, "reason": "short reason"}]';

    const aiResponse = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-api-key": ANTHROPIC_API_KEY,
        "anthropic-version": "2023-06-01",
      },
      body: JSON.stringify({
        model: "claude-haiku-4-5-20251001",
        max_tokens: 1000,
        messages: [{ role: "user", content: prompt }],
      }),
    });

    const aiData = await aiResponse.json();
    const rawText = (aiData.content || []).map((b) => b.text || "").join("");
    const cleanedText = rawText.replace(/```json|```/g, "").trim();

    let parsed;
    try {
      parsed = JSON.parse(cleanedText);
    } catch (_e) {
      parsed = [];
    }

    const validIds = new Set(candidateIds);
    const rows = parsed
      .filter((m) => m && validIds.has(m.id))
      .map((m) => ({
        profile_id: myId,
        matched_profile_id: m.id,
        score: Math.max(0, Math.min(1, Number(m.score) || 0)),
        reason: String(m.reason || "").slice(0, 200),
        generated_at: new Date().toISOString(),
      }));

    if (rows.length > 0) {
      await admin
        .from("ai_match_scores")
        .upsert(rows, { onConflict: "profile_id,matched_profile_id" });
    }

    const resultProfiles = candidates.filter((c) => rows.some((r) => r.matched_profile_id === c.id));
    const results = rows.map((r) => ({
      ...r,
      profile: resultProfiles.find((p) => p.id === r.matched_profile_id) || null,
    })).filter((r) => r.profile);

    return new Response(JSON.stringify({ matches: results, fromCache: false }), {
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
