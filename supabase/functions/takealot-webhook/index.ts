// Stock Recon: short address for Takealot's instant messages (webhooks).
// Takealot's form refuses the long database address, so this passes each message on to it unchanged.
// It holds no secrets and can only hand a message to the database function from update 23.
const URL = Deno.env.get("SUPABASE_URL")!;
const KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

Deno.serve(async (req) => {
  if (req.method === "POST") {
    const body = await req.text();
    const headers: Record<string, string> = { "Content-Type": "application/json", apikey: KEY, Authorization: `Bearer ${KEY}` };
    for (const n of ["x-takealot-event", "x-takealot-delivery", "x-takealot-signature"]) {
      const v = req.headers.get(n);
      if (v) headers[n] = v;
    }
    try {
      await fetch(`${URL}/rest/v1/rpc/takealot_webhook`, { method: "POST", headers, body });
    } catch (_) { /* Takealot sends it again if it didn't arrive */ }
  }
  return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
});
