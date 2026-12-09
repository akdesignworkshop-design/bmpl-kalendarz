// BMPL kalendarz — wysyłka maili z tabeli public.outbox (Brevo lub Resend).
// Sekrety w Supabase → Edge Functions → Secrets:
//   BREVO_API_KEY  (albo RESEND_API_KEY)
//   MAIL_FROM      adres nadawcy potwierdzony w usłudze, np. kalendarz@bhaktimarga.pl
//   MAIL_FROM_NAME (opcjonalnie) domyślnie "Bhakti Marga Polska · Kalendarz"
// Funkcja wysyła tylko maile z outbox, które jeszcze nie wyszły — wywołanie z zewnątrz nie może wysłać nic innego.
import { createClient } from "jsr:@supabase/supabase-js@2";

function secretKey(): string {
  try { const k = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); const v = k.default ?? Object.values(k)[0]; if (v) return String(v); } catch { /* starszy format */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
}
const sb = createClient(Deno.env.get("SUPABASE_URL")!, secretKey(), { auth: { persistSession: false } });
const FROM = Deno.env.get("MAIL_FROM") ?? "";
const FROM_NAME = Deno.env.get("MAIL_FROM_NAME") ?? "Bhakti Marga Polska · Kalendarz";
const BREVO = Deno.env.get("BREVO_API_KEY");
const RESEND = Deno.env.get("RESEND_API_KEY");

async function send(r: { to_email: string; to_name: string | null; subject: string; html: string }) {
  if (BREVO) {
    const res = await fetch("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: { "api-key": BREVO, "content-type": "application/json", accept: "application/json" },
      body: JSON.stringify({ sender: { email: FROM, name: FROM_NAME }, to: [{ email: r.to_email, name: r.to_name || undefined }], subject: r.subject, htmlContent: r.html }),
    });
    if (!res.ok) throw new Error(`Brevo ${res.status}: ${await res.text()}`);
    return;
  }
  if (RESEND) {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { authorization: `Bearer ${RESEND}`, "content-type": "application/json" },
      body: JSON.stringify({ from: `${FROM_NAME} <${FROM}>`, to: [r.to_email], subject: r.subject, html: r.html }),
    });
    if (!res.ok) throw new Error(`Resend ${res.status}: ${await res.text()}`);
    return;
  }
  throw new Error("Brak klucza BREVO_API_KEY / RESEND_API_KEY");
}

Deno.serve(async (req) => {
  let id: number | null = null;
  try { const b = await req.json(); id = Number(b?.id) || null; } catch { /* bez treści = wyślij zaległe */ }
  let q = sb.from("outbox").select("*").is("sent_at", null).lt("attempts", 5).order("id").limit(30);
  if (id) q = q.eq("id", id);
  const { data: rows, error } = await q;
  if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500 });
  let sent = 0;
  for (const r of rows ?? []) {
    try {
      if (!FROM) throw new Error("Brak MAIL_FROM");
      await send(r);
      await sb.from("outbox").update({ sent_at: new Date().toISOString(), error: null, attempts: r.attempts + 1 }).eq("id", r.id);
      sent++;
    } catch (e) {
      await sb.from("outbox").update({ error: String((e as Error).message ?? e).slice(0, 500), attempts: r.attempts + 1 }).eq("id", r.id);
    }
  }
  return new Response(JSON.stringify({ sent, checked: rows?.length ?? 0 }), { headers: { "content-type": "application/json" } });
});
