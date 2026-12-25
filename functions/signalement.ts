// Talk International : fonction « signalement » (Supabase Edge Function)
// Envoie à l'équipe un e-mail pour chaque nouveau signalement, une seule fois, avec 5 essais au plus.
// Appelée chaque minute par la tâche planifiée « talk-signalements ». Elle ne reçoit et ne renvoie aucune donnée personnelle.
// Utilise les secrets déjà en place : BREVO_API_KEY, MAIL_FROM et SITE_URL (facultatif).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BREVO = Deno.env.get("BREVO_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "";
const SITE = Deno.env.get("SITE_URL") ?? "https://talk-international.com/";
const esc = (x: unknown) => String(x ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });

Deno.serve(async () => {
  if (!BREVO || !MAIL_FROM) return json({ configure: false });
  const { data, error } = await db.from("signalements").select("*").is("mail_le", null).lt("essais", 5).order("id").limit(20);
  if (error) return json({ erreur: "lecture" }, 500);
  let envoyes = 0, erreurs = 0;
  for (const s of data ?? []) {
    // on réserve l'envoi avant d'envoyer, pour ne jamais l'envoyer en double
    const { data: pris } = await db.from("signalements").update({ mail_le: new Date().toISOString(), essais: s.essais + 1 }).eq("id", s.id).is("mail_le", null).select("id");
    if (!pris?.length) continue;
    const prof = s.sens === "eleve_prof", qui = prof ? "L'élève" : "Le prof", cible = prof ? "le prof" : "l'élève";
    const quand = new Date(s.created_at).toLocaleString("fr-FR", { timeZone: "Europe/Paris", dateStyle: "long", timeStyle: "short" }) + " (heure de Paris)";
    const intro = `${qui} ${s.auteur} (${s.auteur_email ?? "sans e-mail"}) signale ${cible} ${s.cible} (${s.cible_email ?? "sans e-mail"}).`;
    const lien = SITE + "#admin", suite = "Ouvrez l'administration, onglet « Signalements », pour agir. La personne signalée n'est pas prévenue.";
    const texte = `Nouveau signalement n°${s.id}\n\n${intro}\n\nMotif : ${s.motif}\n${quand}\n\n${s.texte}\n\n${suite}\n${lien}`;
    const html = `<div style="background:#f3f5f4;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:520px;margin:auto;background:#fff;border-radius:16px;overflow:hidden"><div style="background:#1f3d3f;color:#fff;padding:18px 24px;font-size:20px;font-weight:bold">Talk International</div><div style="padding:24px;font-size:16px;line-height:1.5"><p style="margin-top:0"><b>Nouveau signalement n°${s.id}</b></p><p>${esc(intro)}</p><p style="background:#ffe9e2;border-radius:10px;padding:12px 16px"><b>${esc(s.motif)}</b><br>${esc(quand)}</p><p style="white-space:pre-wrap">${esc(s.texte)}</p><p>${esc(suite)}</p><p><a href="${esc(lien)}" style="display:inline-block;background:#f8d45c;color:#10211f;padding:12px 20px;border-radius:24px;text-decoration:none;font-weight:bold">Ouvrir l'administration</a></p></div></div></div>`;
    try {
      const rep = await fetch("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        headers: { "api-key": BREVO, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ sender: { name: "Talk International", email: MAIL_FROM }, to: [{ email: MAIL_FROM }], subject: `Signalement n°${s.id} : ${s.motif}`, htmlContent: html, textContent: texte }),
      });
      if (!rep.ok) throw new Error("Brevo " + rep.status);
      envoyes++;
    } catch (e) {
      erreurs++;
      console.error("E-mail signalement", s.id, (e as Error).message);
      await db.from("signalements").update({ mail_le: null }).eq("id", s.id);
    }
  }
  return json({ envoyes, erreurs });
});
